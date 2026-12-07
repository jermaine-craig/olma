import type { Pt } from "./scene-config";

// The macOS arrow pointer, drawn in stage space. The OS cursor is hidden on the
// stage (cursor: none) so this is the only pointer on screen — the single
// biggest tell that sells "real screen recording". A quick scale dip on click.
export function Cursor({ pos, clicking }: { pos: Pt; clicking: boolean }) {
  return (
    // Outer: position only, updated every frame by the timeline clock. No CSS
    // transition here — a transition fighting per-frame updates is what stutters.
    <div
      className="pointer-events-none absolute left-0 top-0 z-[200]"
      style={{
        transform: `translate(${pos.x}px, ${pos.y}px)`,
        filter: "drop-shadow(0 1px 1.5px rgba(0,0,0,0.35))",
      }}
    >
      {/* Inner: the discrete click dip — the one thing that *should* transition. */}
      <div
        style={{
          transform: `scale(${clicking ? 0.86 : 1})`,
          transformOrigin: "4px 3px",
          transition: "transform 90ms ease-out",
        }}
      >
        <svg width="26" height="30" viewBox="0 0 26 30" fill="none" aria-hidden="true">
          {/* classic arrow: white fill, thin black outline */}
          <path
            d="M5.5 3.2 L5.5 23.6 L10.4 18.9 L13.9 26.7 L17.1 25.3 L13.6 17.6 L20.4 17.6 Z"
            fill="white"
            stroke="black"
            strokeWidth="1.4"
            strokeLinejoin="round"
          />
        </svg>
      </div>
    </div>
  );
}
