/* eslint-disable @next/next/no-img-element */
import { MacWindow } from "../mac-window";
import { RichText } from "../field-text";
import { SCRIPT, WINDOWS } from "../scene-config";
import {
  IconActivity,
  IconDMs,
  IconDrafts,
  IconEmoji,
  IconHome,
  IconMention,
  IconPlus,
  IconSend,
  IconUnreads,
} from "../icons";

const AUBERGINE = "#3a0e3c";
const LILAC = "#f4e9f5";

export function SlackWindow({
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
  const r = WINDOWS.slack;
  const s = SCRIPT.slack;
  return (
    <MacWindow
      {...r}
      focused={focused}
      z={z}
      titleBar={<span className="text-[12.5px] font-medium text-black/55">Olma — Slack</span>}
    >
      <div className="flex h-full">
        {/* narrow app rail */}
        <div
          className="flex w-[60px] flex-col items-center gap-5 pt-4 text-white/70"
          style={{ backgroundColor: AUBERGINE }}
        >
          {/* workspace icon — the real Olma mark */}
          <img
            src="/demo-icons/olma.png"
            alt=""
            className="h-9 w-9 rounded-[10px] object-cover"
            draggable={false}
          />
          <RailIcon active>
            <IconHome size={21} />
          </RailIcon>
          <RailIcon>
            <IconDMs size={21} />
          </RailIcon>
          <RailIcon>
            <IconActivity size={21} />
          </RailIcon>
          <img
            src="/demo-icons/user.jpg"
            alt=""
            className="mt-auto mb-4 h-8 w-8 rounded-[8px] object-cover"
            draggable={false}
          />
        </div>

        {/* channel column */}
        <div className="w-[218px] shrink-0 px-3 pt-3" style={{ backgroundColor: LILAC }}>
          <div className="flex items-center gap-1 px-1 pb-3 text-[15px] font-bold text-black/80">
            Olma <span className="text-[10px] text-black/40">▾</span>
          </div>
          <Row muted icon={<IconUnreads size={15} />}>
            Unreads
          </Row>
          <Row muted icon={<IconDrafts size={15} />}>
            Drafts &amp; sent
          </Row>
          <div className="px-1 pb-1 pt-3 text-[12px] font-semibold text-black/45">Channels</div>
          <Row># announcements</Row>
          <Row active># {s.channel}</Row>
          <div className="px-1 pb-1 pt-3 text-[12px] font-semibold text-black/45">Direct messages</div>
          <Row badge={1} avatar="/demo-icons/lisa.jpg">
            Lisa
          </Row>
          <Row badge={2} avatar="/demo-icons/dario.jpg">
            Dario
          </Row>
        </div>

        {/* message area */}
        <div className="flex flex-1 flex-col bg-white">
          <div className="flex items-center gap-1 border-b border-black/[0.07] px-5 py-3 text-[15px] font-bold text-black/80">
            # {s.channel} <span className="text-[10px] text-black/40">▾</span>
          </div>

          <div className="flex-1 px-5 pt-5">
            <div className="text-[19px] font-bold text-black/85">👋 Welcome to #{s.channel}</div>
            <div className="mt-1 max-w-[380px] text-[13px] leading-relaxed text-black/45">
              This channel is for the team standup. Share what you shipped, what&apos;s next, and any
              blockers.
            </div>

            <div className="my-5 flex items-center gap-3 text-[12px] text-black/35">
              <div className="h-px flex-1 bg-black/10" />
              <span className="rounded-full border border-black/10 px-2 py-[2px] font-medium">Today</span>
              <div className="h-px flex-1 bg-black/10" />
            </div>

            <Message name="Lisa" time="10:00 AM" avatar="/demo-icons/lisa.jpg">
              ☕ Morning team, any updates from last week?
            </Message>
          </div>

          {/* composer — where the dictated message lands */}
          <div className="px-5 pb-5 pt-2">
            <div className="rounded-[10px] border border-black/15 px-3 py-3">
              <div className="min-h-[20px] text-[14px] leading-[1.5] text-black/80">
                <RichText
                  blocks={s.body}
                  revealed={revealed}
                  flash={flash}
                  caret={focused}
                  placeholder={`Message #${s.channel}`}
                />
              </div>
              <div className="mt-2 flex items-center gap-3 text-black/40">
                <IconPlus size={17} />
                <IconEmoji size={17} />
                <IconMention size={17} />
                <IconSend size={17} className="ml-auto text-black/30" />
              </div>
            </div>
          </div>
        </div>
      </div>
    </MacWindow>
  );
}

function RailIcon({ children, active }: { children: React.ReactNode; active?: boolean }) {
  return (
    <div
      className={`grid h-9 w-9 place-items-center rounded-[10px] text-[17px] ${
        active ? "bg-white/15 text-white" : "text-white/65"
      }`}
    >
      {children}
    </div>
  );
}

function Row({
  children,
  active,
  muted,
  badge,
  avatar,
  icon,
}: {
  children: React.ReactNode;
  active?: boolean;
  muted?: boolean;
  badge?: number;
  avatar?: string;
  icon?: React.ReactNode;
}) {
  return (
    <div
      className={`flex items-center gap-2 rounded-[7px] px-2 py-[5px] text-[13.5px] ${
        active ? "bg-[#5b1f5e] font-semibold text-white" : muted ? "text-black/50" : "text-black/70"
      }`}
    >
      {icon ? <span className="shrink-0 opacity-90">{icon}</span> : null}
      {avatar ? (
        <img src={avatar} alt="" className="h-[18px] w-[18px] shrink-0 rounded-[5px] object-cover" draggable={false} />
      ) : null}
      <span className="truncate">{children}</span>
      {badge ? (
        <span className="ml-auto grid h-[18px] min-w-[18px] place-items-center rounded-full bg-[#5b1f5e] px-1 text-[11px] font-bold text-white">
          {badge}
        </span>
      ) : null}
    </div>
  );
}

function Message({
  name,
  time,
  avatar,
  children,
}: {
  name: string;
  time: string;
  avatar: string;
  children: React.ReactNode;
}) {
  return (
    <div className="flex gap-3">
      <img src={avatar} alt="" className="h-9 w-9 shrink-0 rounded-[9px] object-cover" draggable={false} />
      <div>
        <div className="flex items-baseline gap-2">
          <span className="text-[14px] font-bold text-black/85">{name}</span>
          <span className="text-[11px] text-black/35">{time}</span>
        </div>
        <div className="text-[14px] leading-[1.5] text-black/80">{children}</div>
      </div>
    </div>
  );
}
