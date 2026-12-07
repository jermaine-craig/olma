// ─────────────────────────────────────────────────────────────────────────────
// THE ONE FILE YOU EDIT TO TUNE THE FILM.
//
// Everything about the demo — the window layout, where the cursor moves, what
// text lands in each app, and the *pacing* of every beat — lives here. The
// scene is authored at a fixed 1920×1080 and scaled to fit on screen, so all
// coordinates below are in that 1920×1080 space.
//
// Pacing model: the film is a flat list of BEATS, each with a `dur` (ms). The
// rendered state at any moment is a pure function of elapsed time (see
// use-timeline.ts), so the scrubber can seek anywhere instantly. To make a beat
// slower/faster, change its `dur`. The `speakMs` on each dictation is the silent
// "speaking" window you'll later fill with ElevenLabs audio.
// ─────────────────────────────────────────────────────────────────────────────

export const STAGE = { width: 1920, height: 1080 };

export type AppId = "gmail" | "slack" | "notes";
export type PillState = "hidden" | "recording" | "processing" | "done";

export type Pt = { x: number; y: number };

// Structured paste content. The whole point: Olma's formatted mode lands real
// structure — headings, bullet lists, paragraph breaks — not one run-on block.
export type Block =
  | { type: "p"; text: string } // paragraph; "\n" inside becomes a line break
  | { type: "h"; text: string } // heading (e.g. a note title)
  | { type: "ul"; items: string[] }; // bullet list

// Window rects in stage space. Windows overlap in a cascade; the focused one
// raises to the front (z + shadow + un-dim). Positions stay fixed on focus so
// cursor targets never move.
export const WINDOWS: Record<AppId, { x: number; y: number; w: number; h: number }> = {
  gmail: { x: 96, y: 150, w: 760, h: 600 },
  slack: { x: 545, y: 130, w: 900, h: 680 },
  notes: { x: 1020, y: 215, w: 780, h: 610 },
};

// Cursor anchor points (stage space): the field the cursor clicks into per app,
// plus a neutral resting spot. Nudge these if the caret/cursor lands off.
export const TARGETS: Record<string, Pt> = {
  rest: { x: 980, y: 980 },
  gmailField: { x: 470, y: 600 },
  slackField: { x: 1010, y: 730 },
  notesField: { x: 1470, y: 440 },
};

// Where the floating Olma pill sits (its centre, stage space).
export const PILL_POS: Pt = { x: 960, y: 92 };

// ── The text that lands in each app (you'll rewrite + voice these) ──────────
// These are the CLEAN outputs Olma pastes. The spoken versions can ramble; the
// magic is hearing the mess and seeing the tidy result.
export const SCRIPT: {
  gmail: { to: string; subject: string; quoted: string; body: Block[] };
  slack: { channel: string; body: Block[] };
  notes: { title: string; preview: string; body: Block[] };
} = {
  gmail: {
    to: "Sarah Whitman",
    subject: "Re: Project brief",
    quoted:
      "Hi, sending over the brief for the new landing page. Let me know if the scope and timeline work on your end. Thanks, Sarah",
    // Email: clean line breaks — greeting, body, sign-off.
    body: [
      { type: "p", text: "Hi Sarah," },
      {
        type: "p",
        text: "Thanks for sending this over. I've read through the brief and the scope looks great. I can have a first draft ready by Thursday, and I'll share a short Loom walking you through the thinking.",
      },
      {
        type: "p",
        text: "If it's easier to talk it through, I'm free for a quick call on Wednesday afternoon.",
      },
      { type: "p", text: "Best,\nHugo" },
    ],
  },
  slack: {
    channel: "standup",
    // Casual one-liner — Slack stays chatty, no formatting.
    body: [
      {
        type: "p",
        text: "morning team! yesterday I shipped the new onboarding flow and squashed that trial card bug. today I'm heads down on the demo film and reviewing Dario's PR. no blockers, shout if you need anything 🙌",
      },
    ],
  },
  notes: {
    // Spoken in French → lands as a clean, formatted English note. The finale.
    title: "Weekend in Lyon",
    preview: "Plan for the weekend in Lyon",
    // The note is already titled; only the body is dictated.
    body: [
      { type: "p", text: "Plan for the weekend:" },
      {
        type: "ul",
        items: [
          "Book the early train on Saturday morning",
          "Find a small hotel near the old town",
          "Make a dinner reservation for two on Saturday night",
          "Pack a warm jacket, it gets cold in the evenings",
        ],
      },
    ],
  },
};

// ── Beats ────────────────────────────────────────────────────────────────────
export type Beat =
  | { kind: "focus"; app: AppId; dur: number; label?: string }
  | { kind: "cursorTo"; target: keyof typeof TARGETS | string; dur: number; label?: string }
  | { kind: "click"; dur: number; label?: string }
  | { kind: "pill"; state: PillState; mode?: string; hint?: string; dur: number; label?: string }
  | { kind: "type"; app: AppId; pill?: PillState; dur: number; label?: string }
  | { kind: "wait"; dur: number; label?: string };

// Audio anchors (ms) lifted from the Hugo.mp3 voiceover via word-level whisper
// timestamps. The visuals follow the voice: the pill listens for exactly as long
// as Hugo dictates, and each block of text lands the instant he finishes it. The
// to-camera lines (intro, the "look what it did" reveals, the outro) play over
// the holds and window transitions between dictations.
//
// To re-sync to a new recording, re-transcribe and update only these numbers.
const AUDIO = {
  gmailSpeakStart: 21_200, // "Hey Sarah…"
  gmailSpeakEnd: 49_120, // …"Cheers, Hugo."
  slackRaise: 64_000, // "Here's our team Slack"
  slackSpeakStart: 66_960, // "Morning team…"
  slackSpeakEnd: 85_760, // …"shout if you need anything."
  notesRaise: 99_000, // "So watch this…"
  notesSpeakStart: 104_640, // "Alors…" (switches to French)
  notesSpeakEnd: 123_430, // …"il fait froid le soir."
  end: 140_150, // end of audio
} as const;

const PASTE_MS = 900; // paste-flash settle before the pill drops away

// Build the beat list against absolute audio times. `until(ms)` returns the
// duration needed to reach that timestamp from the running clock, so each beat
// is defined by *when the next thing happens* rather than a guessed length.
function buildTimeline(): Beat[] {
  let t = 0;
  const until = (ms: number) => {
    const d = ms - t;
    t = ms;
    return d;
  };

  return [
    // Intro to camera; Gmail is already open. Cursor rests, then glides to the
    // reply field and clicks just as Hugo starts dictating.
    { kind: "focus", app: "gmail", dur: until(300), label: "open Gmail" },
    { kind: "wait", dur: until(AUDIO.gmailSpeakStart - 2_000), label: "intro (to camera)" },
    { kind: "cursorTo", target: "gmailField", dur: until(AUDIO.gmailSpeakStart - 400), label: "→ reply field" },
    { kind: "click", dur: until(AUDIO.gmailSpeakStart), label: "click reply" },
    { kind: "pill", state: "recording", dur: until(AUDIO.gmailSpeakEnd), label: "🎙 Gmail dictation" },
    { kind: "type", app: "gmail", pill: "hidden", dur: until(AUDIO.gmailSpeakEnd + PASTE_MS), label: "paste email" },

    // Gmail reveal to camera, then Slack raises and the cursor moves to the composer.
    { kind: "wait", dur: until(AUDIO.slackRaise), label: "reveal (to camera)" },
    { kind: "focus", app: "slack", dur: until(AUDIO.slackRaise + 300), label: "raise Slack" },
    { kind: "cursorTo", target: "slackField", dur: until(AUDIO.slackSpeakStart - 400), label: "→ composer" },
    { kind: "click", dur: until(AUDIO.slackSpeakStart), label: "click composer" },
    { kind: "pill", state: "recording", dur: until(AUDIO.slackSpeakEnd), label: "🎙 Slack dictation" },
    { kind: "type", app: "slack", pill: "hidden", dur: until(AUDIO.slackSpeakEnd + PASTE_MS), label: "paste standup" },

    // Slack reveal + "here's the translation bit" to camera, then Notes raises.
    { kind: "wait", dur: until(AUDIO.notesRaise), label: "to camera" },
    { kind: "focus", app: "notes", dur: until(AUDIO.notesRaise + 300), label: "raise Notes" },
    { kind: "wait", dur: until(AUDIO.notesSpeakStart - 2_400), label: "to camera" },
    { kind: "cursorTo", target: "notesField", dur: until(AUDIO.notesSpeakStart - 400), label: "→ note body" },
    { kind: "click", dur: until(AUDIO.notesSpeakStart), label: "click note" },
    { kind: "pill", state: "recording", dur: until(AUDIO.notesSpeakEnd), label: "🎙 French dictation" },
    { kind: "type", app: "notes", pill: "hidden", dur: until(AUDIO.notesSpeakEnd + PASTE_MS), label: "paste note" },

    // Outro to camera.
    { kind: "wait", dur: until(AUDIO.end), label: "outro (to camera)" },
  ];
}

export const TIMELINE: Beat[] = buildTimeline();

export const TOTAL_MS = TIMELINE.reduce((sum, b) => sum + b.dur, 0);
