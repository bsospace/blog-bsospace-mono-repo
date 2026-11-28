export type SeasonId =
  | "default"
  | "newyear"
  | "valentine"
  | "songkran"
  | "halloween"
  | "loykrathong"
  | "christmas";

export interface SeasonTheme {
  id: SeasonId;
  label: string;
  emoji: string;
  /** [startMonth, startDay, endMonth, endDay] — inclusive, same year. */
  range: [number, number, number, number] | null;
  from: string;
  via: string;
  to: string;
  border: string;
  ring: string;
  badge: string;
  ogImage: string;
  ogAlt: string;
}

export const DEFAULT_SEASON: SeasonTheme = {
  id: "default",
  label: "Software Engineering Knowledge Hub",
  emoji: "🧡",
  range: null,
  from: "#fb923c",
  via: "#f87171",
  to: "#facc15",
  border: "rgba(251,146,60,0.45)",
  ring: "rgba(251,146,60,0.25)",
  badge: "rgba(124,45,18,0.35)",
  ogImage: "/og/default.png",
  ogAlt: "BSO Blog - Software Engineering Knowledge Hub",
};

export const SEASONS: SeasonTheme[] = [
  {
    id: "newyear",
    label: "Happy New Year",
    emoji: "🎆",
    range: [1, 1, 1, 15],
    from: "#f59e0b",
    via: "#fbbf24",
    to: "#fde047",
    border: "rgba(245,158,11,0.5)",
    ring: "rgba(245,158,11,0.3)",
    badge: "rgba(120,53,15,0.4)",
    ogImage: "/og/newyear.png",
    ogAlt: "BSO Blog - Happy New Year",
  },
  {
    id: "valentine",
    label: "Happy Valentine's Day",
    emoji: "💖",
    range: [2, 1, 2, 15],
    from: "#f472b6",
    via: "#fb7185",
    to: "#fda4af",
    border: "rgba(244,114,182,0.5)",
    ring: "rgba(244,114,182,0.3)",
    badge: "rgba(131,24,67,0.4)",
    ogImage: "/og/valentine.png",
    ogAlt: "BSO Blog - Happy Valentine's Day",
  },
  {
    id: "songkran",
    label: "Happy Songkran",
    emoji: "💦",
    range: [4, 10, 4, 20],
    from: "#38bdf8",
    via: "#22d3ee",
    to: "#a7f3d0",
    border: "rgba(56,189,248,0.5)",
    ring: "rgba(56,189,248,0.3)",
    badge: "rgba(8,47,73,0.4)",
    ogImage: "/og/songkran.png",
    ogAlt: "BSO Blog - Happy Songkran",
  },
  {
    id: "halloween",
    label: "Happy Halloween",
    emoji: "🎃",
    range: [10, 1, 10, 31],
    from: "#f97316",
    via: "#a855f7",
    to: "#facc15",
    border: "rgba(249,115,22,0.5)",
    ring: "rgba(168,85,247,0.3)",
    badge: "rgba(67,20,95,0.45)",
    ogImage: "/og/halloween.png",
    ogAlt: "BSO Blog - Happy Halloween",
  },
  {
    id: "loykrathong",
    label: "Happy Loy Krathong",
    emoji: "🏮",
    range: [11, 1, 11, 25],
    from: "#a78bfa",
    via: "#f0abfc",
    to: "#fbbf24",
    border: "rgba(167,139,250,0.5)",
    ring: "rgba(167,139,250,0.3)",
    badge: "rgba(59,7,100,0.45)",
    ogImage: "/og/loykrathong.png",
    ogAlt: "BSO Blog - Happy Loy Krathong",
  },
  {
    id: "christmas",
    label: "Merry Christmas",
    emoji: "🎄",
    range: [12, 1, 12, 31],
    from: "#ef4444",
    via: "#22c55e",
    to: "#eab308",
    border: "rgba(239,68,68,0.5)",
    ring: "rgba(34,197,94,0.25)",
    badge: "rgba(127,29,29,0.4)",
    ogImage: "/og/christmas.png",
    ogAlt: "BSO Blog - Merry Christmas from BSO Space",
  },
];

/**
 * Returns the season active on `date`. `override` (e.g. `?season=halloween`)
 * is for previews and screenshot capture only.
 */
export function getSeason(date: Date = new Date(), override?: string | null): SeasonTheme {
  if (override) {
    if (override === "default") return DEFAULT_SEASON;
    const forced = SEASONS.find((season) => season.id === override);
    if (forced) return forced;
  }

  const month = date.getMonth() + 1;
  const day = date.getDate();

  return (
    SEASONS.find((season) => {
      if (!season.range) return false;
      const [startMonth, startDay, endMonth, endDay] = season.range;
      return (
        startMonth === endMonth &&
        month === startMonth &&
        day >= startDay &&
        day <= endDay
      );
    }) ?? DEFAULT_SEASON
  );
}
