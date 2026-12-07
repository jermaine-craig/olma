import { MacWindow } from "../mac-window";
import { RichText } from "../field-text";
import { SCRIPT, WINDOWS } from "../scene-config";

export function GmailWindow({
  focused,
  z,
  revealed,
  flash,
}: {
  focused: boolean;
  z: number;
  revealed: boolean;
  flash: number;
}) {
  const r = WINDOWS.gmail;
  const g = SCRIPT.gmail;
  return (
    <MacWindow
      {...r}
      focused={focused}
      z={z}
      titleBar={<span className="text-[12.5px] font-medium text-black/55">Gmail — Reply</span>}
      className="flex flex-col"
    >
      {/* compose header */}
      <div className="border-b border-black/[0.07] px-6 pb-3 pt-4">
        <div className="text-[15px] font-semibold text-black/85">{g.subject}</div>
        <div className="mt-1 flex items-center gap-2 text-[12.5px] text-black/45">
          <span>To</span>
          <span className="rounded-full bg-black/[0.05] px-2 py-[2px] text-black/70">{g.to}</span>
        </div>
      </div>

      {/* reply body — where the dictated text lands */}
      <div className="flex-1 px-6 pt-5">
        <RichText
          blocks={g.body}
          revealed={revealed}
          flash={flash}
          caret={focused}
          className="text-[14.5px] leading-[1.6] text-black/80"
        />
      </div>

      {/* toolbar */}
      <div className="flex items-center gap-3 px-6 pb-4 pt-2">
        <span className="rounded-full bg-[#0b57d0] px-4 py-[7px] text-[13px] font-medium text-white">
          Send
        </span>
        <span className="text-black/35">▾</span>
        <div className="ml-1 flex items-center gap-[14px] text-black/40">
          <ToolIcon label="Attach files">
            <path d="M21.4 11.05 12.3 20.1a5 5 0 0 1-7.07-7.07l9.19-9.19a3.33 3.33 0 0 1 4.71 4.71l-9.2 9.19a1.67 1.67 0 0 1-2.36-2.36l8.49-8.49" />
          </ToolIcon>
          <ToolIcon label="Insert photo">
            <rect x="3" y="4" width="18" height="16" rx="2" />
            <circle cx="8.5" cy="9.5" r="1.5" />
            <path d="m21 16-5-5L5 20" />
          </ToolIcon>
          <ToolIcon label="Insert emoji">
            <circle cx="12" cy="12" r="9" />
            <path d="M8.5 14.5a4.5 4.5 0 0 0 7 0" />
            <path d="M9 9.5h.01M15 9.5h.01" />
          </ToolIcon>
        </div>
      </div>
    </MacWindow>
  );
}

function ToolIcon({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <svg
      width="19"
      height="19"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.7"
      strokeLinecap="round"
      strokeLinejoin="round"
      role="img"
      aria-label={label}
    >
      {children}
    </svg>
  );
}
