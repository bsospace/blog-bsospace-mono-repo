"use client";

import { useTheme } from "next-themes";
import { useState, useEffect } from "react";
import { MoonIcon } from "./moon-icon";
import { SunIcon } from "./sun-icon";
import { buttonHover } from "@/lib/button-styles";

export default function ThemeSwitcher() {
  const { theme, setTheme } = useTheme();
  const [mounted, setMounted] = useState(false);

  // prevent flickering by ensuring the component is mounted before rendering
  useEffect(() => setMounted(true), []);

  if (!mounted) return null;

  return (
    <div className="flex items-center space-x-2">
      {theme === "dark" ? (
        <button
          type="button"
          onClick={() => setTheme("light")}
          aria-label="Switch to light theme"
          className={`${buttonHover} flex items-center justify-center p-1.5 ml-2`}
        >
          <MoonIcon className="w-5 h-5 text-white" />
        </button>
      ) : (
        <button
          type="button"
          onClick={() => setTheme("dark")}
          aria-label="Switch to dark theme"
          className={`${buttonHover} flex items-center justify-center p-1.5 ml-2`}
        >
          <SunIcon className="w-5 h-5 text-yellow-500" />
        </button>
      )}
    </div>
  );
}
