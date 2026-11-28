// Static asset module declarations.
//
// Next.js generates next-env.d.ts during `next build`/`next dev`, but that file
// is gitignored. A bare `tsc --noEmit` (as CI runs before the build) therefore
// cannot resolve static image imports such as `import logo from ".../logo.svg"`.
declare module "*.svg" {
  import type { StaticImageData } from "next/image";

  const content: StaticImageData;
  export default content;
}

declare module "*.png" {
  import type { StaticImageData } from "next/image";

  const content: StaticImageData;
  export default content;
}

declare module "*.webp" {
  import type { StaticImageData } from "next/image";

  const content: StaticImageData;
  export default content;
}
