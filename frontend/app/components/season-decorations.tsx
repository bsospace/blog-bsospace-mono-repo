"use client";

import type { CSSProperties } from "react";
import { Snowfall } from "./christmas/snowfall";
import { ChristmasTree } from "./christmas/christmas-tree";
import { ChristmasLights } from "./christmas/christmas-lights";
import type { SeasonId } from "../configs/seasons";

function Floaters({
  emoji,
  count,
  direction = "up",
  className = "",
}: {
  emoji: string;
  count: number;
  direction?: "up" | "down";
  className?: string;
}) {
  return (
    <>
      {Array.from({ length: count }).map((_, i) => {
        const left = (i * 37 + 11) % 100;
        const delay = (i * 0.7) % 12;
        const duration = 9 + (i % 5) * 2;
        const size = 14 + (i % 4) * 6;
        return (
          <span
            key={i}
            className={`absolute select-none ${className}`}
            style={
              {
                left: `${left}%`,
                fontSize: `${size}px`,
                animation: `season-${direction === "up" ? "float-up" : "fall-down"} ${duration}s linear ${delay}s infinite`,
                opacity: 0,
              } as CSSProperties
            }
          >
            {emoji}
          </span>
        );
      })}
    </>
  );
}

function Fireworks() {
  return (
    <>
      {[
        { left: "18%", top: "16%", color: "#fbbf24", delay: "0s" },
        { left: "52%", top: "10%", color: "#f472b6", delay: "1.2s" },
        { left: "78%", top: "22%", color: "#38bdf8", delay: "2.1s" },
      ].map((burst, i) => (
        <span
          key={i}
          className="absolute h-40 w-40 rounded-full"
          style={{
            left: burst.left,
            top: burst.top,
            background: `radial-gradient(circle, ${burst.color} 0%, transparent 62%)`,
            animation: `season-firework 3.2s ease-out ${burst.delay} infinite`,
          }}
        />
      ))}
    </>
  );
}

function Pumpkins() {
  return (
    <>
      {Array.from({ length: 10 }).map((_, i) => (
        <span
          key={`p-${i}`}
          className="absolute select-none"
          style={{
            left: `${(i * 41 + 7) % 100}%`,
            fontSize: `${22 + (i % 3) * 10}px`,
            animation: `season-float-up ${12 + (i % 4)}s linear ${(i * 0.9) % 10}s infinite`,
            opacity: 0,
          }}
        >
          🎃
        </span>
      ))}
      {Array.from({ length: 5 }).map((_, i) => (
        <span
          key={`b-${i}`}
          className="absolute select-none"
          style={{
            left: `${(i * 53 + 30) % 100}%`,
            top: `${10 + i * 9}%`,
            fontSize: "24px",
            animation: `season-drift ${8 + i}s ease-in-out ${i * 0.6}s infinite alternate`,
          }}
        >
          🦇
        </span>
      ))}
    </>
  );
}

function Lanterns() {
  return (
    <>
      {Array.from({ length: 12 }).map((_, i) => (
        <span
          key={i}
          className="absolute select-none"
          style={{
            left: `${(i * 43 + 9) % 100}%`,
            fontSize: `${20 + (i % 4) * 7}px`,
            animation: `season-float-up ${14 + (i % 5) * 2}s linear ${(i * 1.1) % 12}s infinite`,
            opacity: 0,
          }}
        >
          🏮
        </span>
      ))}
    </>
  );
}

export default function SeasonDecorations({ season }: { season: SeasonId }) {
  if (season === "default") return null;

  return (
    <div className="pointer-events-none fixed inset-0 z-0 overflow-hidden" aria-hidden="true">
      {season === "christmas" && (
        <>
          <Snowfall count={80} color="255,255,255" />
          <div className="absolute left-4 top-24 hidden opacity-70 md:block">
            <ChristmasLights />
          </div>
          <div className="absolute right-4 top-32 hidden md:block">
            <ChristmasTree />
          </div>
          <div className="absolute bottom-6 left-10 hidden opacity-60 lg:block">
            <ChristmasTree />
          </div>
        </>
      )}

      {season === "newyear" && <Fireworks />}

      {season === "valentine" && (
        <>
          <Floaters emoji="💖" count={16} />
          <Floaters emoji="💕" count={10} />
        </>
      )}

      {season === "songkran" && (
        <>
          <Floaters emoji="💧" count={22} direction="down" />
          <div
            className="absolute inset-x-0 bottom-0 h-24"
            style={{
              background:
                "linear-gradient(to top, rgba(56,189,248,0.35), rgba(34,211,238,0.12), transparent)",
            }}
          />
        </>
      )}

      {season === "halloween" && <Pumpkins />}

      {season === "loykrathong" && <Lanterns />}
    </div>
  );
}
