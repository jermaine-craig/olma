/* eslint-disable @next/next/no-img-element */
import type { AppId } from "./scene-config";

// Bottom-centre dock: frosted glass tray with the three demo apps + Olma, using
// the real app icons (public/demo-icons: genuine macOS Notes + Slack icons, the
// official Gmail logo). The active app shows the running-indicator dot.
//
// All sizes are explicit pixels — NOT percentages. Percentage sizing on the
// icon tiles collapsed in some browsers, letting the raw (1280px) images render
// at natural size. Fixed px renders identically everywhere.
const SLOT = 67; // icon slot; full-bleed .icns icons fill this (their built-in margin ≈ the tile)
const TILE = 55; // visible footprint for icons without that margin (Olma, Gmail)
const GMAIL_MARK = 34; // the Gmail logo inside its white tile

export function Dock({ focusedApp }: { focusedApp: AppId | null }) {
  return (
    <div className="absolute bottom-5 left-1/2 -translate-x-1/2">
      <div
        className="flex items-end gap-1 rounded-[24px] px-4 py-3"
        style={{
          background: "rgba(255,255,255,0.28)",
          border: "0.5px solid rgba(255,255,255,0.5)",
          boxShadow: "0 12px 40px -8px rgba(15,18,40,0.35), inset 0 0 0 0.5px rgba(255,255,255,0.2)",
          backdropFilter: "blur(24px) saturate(1.6)",
          WebkitBackdropFilter: "blur(24px) saturate(1.6)",
        }}
      >
        <Icon running={focusedApp === null}>
          {/* Olma's app icon is a full-bleed white squircle (no Apple margin). */}
          <NormTile>
            <img
              src="/demo-icons/olma.png"
              alt=""
              width={TILE}
              height={TILE}
              className="object-cover"
              draggable={false}
            />
          </NormTile>
        </Icon>
        <Icon running={focusedApp === "gmail"}>
          {/* Gmail has no Mac app — its logo sits on a white PWA tile. */}
          <NormTile className="bg-white">
            <img
              src="/demo-icons/gmail.png"
              alt=""
              width={GMAIL_MARK}
              height={GMAIL_MARK}
              className="object-contain"
              draggable={false}
            />
          </NormTile>
        </Icon>
        <Icon running={focusedApp === "slack"}>
          <FullIcon src="/demo-icons/slack.png" />
        </Icon>
        <Icon running={focusedApp === "notes"}>
          <FullIcon src="/demo-icons/notes.png" />
        </Icon>
      </div>
    </div>
  );
}

// Real .icns icons already carry their own rounded-square shape + margin.
function FullIcon({ src }: { src: string }) {
  return (
    <img src={src} alt="" width={SLOT} height={SLOT} className="object-contain" draggable={false} />
  );
}

// A fixed-size tile for icons that lack the macOS icon-grid margin, so every
// dock icon ends up the same visible size.
function NormTile({ children, className }: { children: React.ReactNode; className?: string }) {
  return (
    <div
      className={`flex items-center justify-center overflow-hidden rounded-[12px] ${className ?? ""}`}
      style={{ width: TILE, height: TILE, boxShadow: "0 1px 2px rgba(0,0,0,0.22)" }}
    >
      {children}
    </div>
  );
}

function Icon({ children, running }: { children: React.ReactNode; running: boolean }) {
  return (
    <div className="relative flex flex-col items-center">
      <div className="flex items-center justify-center" style={{ width: SLOT, height: SLOT }}>
        {children}
      </div>
      <span
        className="absolute -bottom-[7px] h-[4px] w-[4px] rounded-full bg-black/55"
        style={{ opacity: running ? 1 : 0 }}
      />
    </div>
  );
}
