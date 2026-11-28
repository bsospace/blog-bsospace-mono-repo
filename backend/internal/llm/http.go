package llm

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"rag-searchbot-backend/config"
	"rag-searchbot-backend/internal/llm_types"
)

// HTTPLLM talks to a self-hosted Ollama server or an OpenAI-compatible
// endpoint, selected by AI_HOST / AI_SELF_HOST / AI_MODEL / AI_API_KEY.
// It replaces the previous AWS Bedrock client; no AWS SDK is required.
type HTTPLLM struct {
	host           string
	model          string
	embeddingModel string
	apiKey         string
	selfHost       bool
	client         *http.Client
}

func NewHTTPLLM(cfg config.Config) *HTTPLLM {
	host := strings.TrimRight(cfg.AIHost, "/")
	selfHost := cfg.AISelfHost == "true" ||
		strings.Contains(strings.ToLower(host), "ollama")
	embeddingModel := cfg.AIEmbeddingModel
	if embeddingModel == "" {
		embeddingModel = cfg.AIModel
	}
	return &HTTPLLM{
		host:           host,
		model:          cfg.AIModel,
		embeddingModel: embeddingModel,
		apiKey:         cfg.AIAPIKey,
		selfHost:       selfHost,
		client:         &http.Client{Timeout: 5 * time.Minute},
	}
}

func (h *HTTPLLM) InvokeLLM(ctx context.Context, prompt string) (string, error) {
	return h.StreamChatCompletion(ctx, []llm_types.ChatMessage{
		{Role: "user", Content: prompt},
	}, func(string) {})
}

func (h *HTTPLLM) StreamChatCompletion(
	ctx context.Context,
	messages []llm_types.ChatMessage,
	streamCallback func(string),
) (string, error) {
	if h.host == "" {
		return "", fmt.Errorf("AI_HOST is not configured")
	}

	msgs := make([]map[string]string, len(messages))
	for i, m := range messages {
		msgs[i] = map[string]string{"role": m.Role, "content": m.Content}
	}

	url := h.host + "/v1/chat/completions"
	if h.selfHost {
		url = h.host + "/api/chat"
	}

	body, err := json.Marshal(map[string]any{
		"model":    h.model,
		"stream":   true,
		"messages": msgs,
	})
	if err != nil {
		return "", fmt.Errorf("marshal chat request: %w", err)
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(body))
	if err != nil {
		return "", fmt.Errorf("build chat request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")
	if !h.selfHost && h.apiKey != "" {
		req.Header.Set("Authorization", "Bearer "+h.apiKey)
	}

	resp, err := h.client.Do(req)
	if err != nil {
		return "", fmt.Errorf("chat request failed: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		raw, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return "", fmt.Errorf("AI provider status %d: %s", resp.StatusCode, strings.TrimSpace(string(raw)))
	}

	var full strings.Builder
	scanner := bufio.NewScanner(resp.Body)
	scanner.Buffer(make([]byte, 64*1024), 1024*1024)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, ":") {
			continue
		}
		if strings.HasPrefix(line, "data:") {
			line = strings.TrimSpace(strings.TrimPrefix(line, "data:"))
		}
		if line == "[DONE]" {
			break
		}

		var chunk map[string]any
		if json.Unmarshal([]byte(line), &chunk) != nil {
			continue
		}
		if providerErr := chunkError(chunk); providerErr != "" {
			return full.String(), fmt.Errorf("AI provider error: %s", providerErr)
		}
		text := chunkText(chunk)
		if text != "" {
			full.WriteString(text)
			if streamCallback != nil {
				streamCallback(text)
			}
		}
	}
	if err := scanner.Err(); err != nil {
		return full.String(), fmt.Errorf("read chat stream: %w", err)
	}
	return full.String(), nil
}

func chunkError(chunk map[string]any) string {
	e, ok := chunk["error"]
	if !ok {
		return ""
	}
	switch v := e.(type) {
	case string:
		return v
	case map[string]any:
		if s, ok := v["message"].(string); ok {
			return s
		}
	}
	return fmt.Sprintf("%v", e)
}

func chunkText(chunk map[string]any) string {
	// Ollama: {"message":{"role":"assistant","content":"..."},"done":false}
	if msg, ok := chunk["message"].(map[string]any); ok {
		if s, ok := msg["content"].(string); ok {
			return s
		}
	}
	// OpenAI-compatible: {"choices":[{"delta":{"content":"..."}}]}
	if choices, ok := chunk["choices"].([]any); ok && len(choices) > 0 {
		if choice, ok := choices[0].(map[string]any); ok {
			if delta, ok := choice["delta"].(map[string]any); ok {
				if s, ok := delta["content"].(string); ok {
					return s
				}
			}
			if s, ok := choice["text"].(string); ok {
				return s
			}
		}
	}
	return ""
}

func (h *HTTPLLM) GenerateEmbedding(ctx context.Context, text string) ([]float32, error) {
	if ctx == nil {
		ctx = context.Background()
	}
	if h.host == "" {
		return nil, fmt.Errorf("AI_HOST is not configured")
	}

	url := h.host + "/v1/embeddings"
	payload := map[string]any{"model": h.embeddingModel, "input": text}
	if h.selfHost {
		url = h.host + "/api/embeddings"
		payload = map[string]any{"model": h.embeddingModel, "prompt": text}
	}

	body, err := json.Marshal(payload)
	if err != nil {
		return nil, fmt.Errorf("marshal embedding request: %w", err)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(body))
	if err != nil {
		return nil, fmt.Errorf("build embedding request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")
	if !h.selfHost && h.apiKey != "" {
		req.Header.Set("Authorization", "Bearer "+h.apiKey)
	}

	resp, err := h.client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("embedding request failed: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		raw, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return nil, fmt.Errorf("embedding provider status %d: %s", resp.StatusCode, strings.TrimSpace(string(raw)))
	}

	var out struct {
		Embedding []float32 `json:"embedding"`
		Data      []struct {
			Embedding []float32 `json:"embedding"`
		} `json:"data"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		return nil, fmt.Errorf("decode embedding response: %w", err)
	}
	if len(out.Embedding) > 0 {
		return out.Embedding, nil
	}
	if len(out.Data) > 0 && len(out.Data[0].Embedding) > 0 {
		return out.Data[0].Embedding, nil
	}
	return nil, fmt.Errorf("no embedding in response")
}
