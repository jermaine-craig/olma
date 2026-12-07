import { cn } from "@/lib/utils";

const SYSTEM_FONT =
  '-apple-system, BlinkMacSystemFont, "SF Pro Text", "SF Pro", "Helvetica Neue", system-ui, sans-serif';

// A macOS window frame: rounded corners, drop shadow, a title bar with traffic
// lights. When unfocused it dims, de-saturates the lights, and softens its
// shadow so the focused window clearly reads as "in front".
export function MacWindow({
  x,
  y,
  w,
  h,
  focused,
  z,
  titleBar,
  children,
  className,
}: {
  x: number;
  y: number;
  w: number;
  h: number;
  focused: boolean;
  z: number;
  titleBar?: React.ReactNode;
  children: React.ReactNode;
  className?: string;
}) {
  return (
    <div
      className="absolute overflow-hidden rounded-[12px] bg-white transition-[box-shadow,transform] duration-[420ms] ease-out"
      style={{
        left: x,
        top: y,
        width: w,
        height: h,
        zIndex: z,
        fontFamily: SYSTEM_FONT,
        // Always fully opaque (no wallpaper bleed-through). Focus is conveyed by
        // an opaque scrim + shadow + a small lift, never by transparency.
        transform: focused ? "translateY(0)" : "translateY(4px)",
        boxShadow: focused
          ? "0 0 0 0.5px rgba(0,0,0,0.16), 0 24px 60px -12px rgba(15,18,30,0.45), 0 8px 20px -8px rgba(15,18,30,0.3)"
          : "0 0 0 0.5px rgba(0,0,0,0.12), 0 14px 36px -16px rgba(15,18,30,0.3)",
      }}
    >
      <TitleBar focused={focused}>{titleBar}</TitleBar>
      <div className={cn("relative", className)} style={{ height: h - TITLE_H }}>
        {children}
      </div>
      {/* opaque inactive-window dim — darkens without making it see-through */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 transition-opacity duration-[420ms] ease-out"
        style={{ backgroundColor: "rgba(28,30,46,0.10)", opacity: focused ? 0 : 1 }}
      />
    </div>
  );
}

const TITLE_H = 38;

function TitleBar({ focused, children }: { focused: boolean; children?: React.ReactNode }) {
  return (
    <div
      className="relative flex items-center px-4"
      style={{ height: TITLE_H, borderBottom: "0.5px solid rgba(0,0,0,0.08)" }}
    >
      <div className="flex items-center gap-2">
        <Light color={focused ? "#ff5f57" : "#cfcfcf"} />
        <Light color={focused ? "#febc2e" : "#cfcfcf"} />
        <Light color={focused ? "#28c840" : "#cfcfcf"} />
      </div>
      <div className="pointer-events-none absolute inset-x-0 flex items-center justify-center">
        {children}
      </div>
    </div>
  );
}

function Light({ color }: { color: string }) {
  return <span className="block h-[12px] w-[12px] rounded-full" style={{ backgroundColor: color }} />;
}
