/**
 * Shared hover treatment for clickable controls.
 *
 * Mirrors the Profile and Notification buttons in the navbar so every button
 * gets the same behaviour: the background shifts to a subtle gray shade, the
 * cursor becomes a pointer, and the change uses the same 200ms transition in
 * both light and dark mode. `focus` is included so keyboard users see the same
 * shade as mouse users.
 */
export const buttonMotion = "cursor-pointer transition-all duration-200";

export const buttonHover = `${buttonMotion} rounded-full hover:bg-gray-100 focus:bg-gray-100 dark:hover:bg-gray-800 dark:focus:bg-gray-800`;
