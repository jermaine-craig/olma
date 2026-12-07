import type { Metadata } from "next";
import { DesktopScene } from "@/components/demo/desktop-scene";

// The interactive demo "studio" — where the film is tuned and rendered. Not
// linked from the site. Visit /studio to tune pacing with the control bar;
// /studio?record=1 for a clean capture; /studio?frames=1 drives the MP4 render
// (Scripts/render-demo.mjs). The public-facing film lives at /demo.
export const metadata: Metadata = {
  title: "Olma studio",
  robots: { index: false, follow: false },
};

export default async function StudioPage({
  searchParams,
}: {
  searchParams: Promise<{ record?: string; t?: string; paused?: string; frames?: string }>;
}) {
  const sp = await searchParams;
  const t = sp.t != null ? Number(sp.t) : undefined;
  return (
    <DesktopScene
      record={sp.record === "1"}
      startMs={Number.isFinite(t) ? t : undefined}
      paused={sp.paused === "1"}
      frames={sp.frames === "1"}
    />
  );
}
