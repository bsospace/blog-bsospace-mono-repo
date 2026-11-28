import { readFile } from "node:fs/promises";
import path from "node:path";
import { getSeason } from "@/app/configs/seasons";

// The image is chosen at request time so share previews follow the calendar
// without a rebuild.
export const dynamic = "force-dynamic";
export const runtime = "nodejs";

export async function GET(request: Request) {
  const { searchParams } = new URL(request.url);
  const season = getSeason(new Date(), searchParams.get("season"));
  const relative = season.ogImage.replace(/^\//, "");

  try {
    const data = await readFile(path.join(process.cwd(), "public", relative));
    return new Response(data, {
      headers: {
        "Content-Type": "image/png",
        "Cache-Control": "public, max-age=3600, s-maxage=3600",
      },
    });
  } catch {
    return new Response("OG image not found", { status: 404 });
  }
}
