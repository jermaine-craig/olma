import { MacWindow } from "../mac-window";
import { RichText } from "../field-text";
import { SCRIPT, WINDOWS } from "../scene-config";

export function NotesWindow({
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
  const r = WINDOWS.notes;
  const n = SCRIPT.notes;
  return (
    <MacWindow
      {...r}
      focused={focused}
      z={z}
      titleBar={<span className="text-[12.5px] font-medium text-black/55">Notes</span>}
    >
      <div className="flex h-full" style={{ backgroundColor: "#fcfbf7" }}>
        {/* note list */}
        <div className="w-[210px] shrink-0 border-r border-black/[0.06] px-2 pt-3">
          <div className="px-2 pb-2 text-[12px] font-semibold text-black/45">Today</div>
          <div className="rounded-[8px] bg-[#fbe7a1] px-3 py-2">
            <div className="text-[13.5px] font-semibold text-black/85">{n.title}</div>
            <div className="mt-[2px] truncate text-[12px] text-black/45">
              <span className="text-black/55">12:03</span> {revealed ? n.preview : "No additional text"}
            </div>
          </div>
          <ListItem title="Dream where I forgot…" time="7:15" snippet="When I put it together…" />
          <ListItem title="List of books" time="7:12" snippet="Doctor Faustus, The…" />
        </div>

        {/* editor — title is already there; only the body is dictated */}
        <div className="flex-1 px-7 pt-5">
          <div className="pb-3 text-center text-[12px] text-black/40">June 22, 2026 at 12:03PM</div>
          <div className="pb-2 text-[18px] font-semibold text-black/85">{n.title}</div>
          <RichText
            blocks={n.body}
            revealed={revealed}
            flash={flash}
            caret={focused}
            className="text-[14.5px] leading-[1.65] text-black/80"
          />
        </div>
      </div>
    </MacWindow>
  );
}

function ListItem({ title, time, snippet }: { title: string; time: string; snippet: string }) {
  return (
    <div className="border-b border-black/[0.05] px-3 py-2">
      <div className="text-[13.5px] font-semibold text-black/75">{title}</div>
      <div className="mt-[2px] truncate text-[12px] text-black/40">
        <span className="text-black/50">{time}</span> {snippet}
      </div>
    </div>
  );
}
