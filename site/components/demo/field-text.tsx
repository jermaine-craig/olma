import type { Block } from "./scene-config";

// "Formatted text lands in a field" primitive used by all three app windows.
// Before the paste: an empty field with a blinking caret (and optional faint
// placeholder). At paste: the full STRUCTURED content appears at once — headings,
// bullet lists, paragraph/line breaks — wrapped in a highlight that fades from
// `flash` → 0 so it reads as freshly inserted. Truthful to how Olma pastes:
// the whole formatted block at once, not typed character by character.
export function RichText({
  blocks,
  revealed,
  flash,
  caret,
  placeholder,
  className,
}: {
  blocks: Block[];
  revealed: boolean;
  flash: number; // 0..1
  caret: boolean; // show blinking caret (field is focused)
  placeholder?: string;
  className?: string;
}) {
  if (!revealed) {
    return (
      <div className={className}>
        {caret ? <Caret /> : null}
        {placeholder ? <span className="text-black/30">{placeholder}</span> : null}
      </div>
    );
  }

  const last = blocks.length - 1;
  return (
    <div className={className}>
      <div
        style={{
          display: "inline-block",
          borderRadius: 5,
          padding: "2px 5px",
          margin: "-2px -5px",
          // Olma-blue selection wash that fades off as the paste settles.
          boxShadow: flash > 0.01 ? `0 0 0 2px hsl(227 97% 58% / ${0.16 * flash})` : "none",
          backgroundColor: flash > 0.01 ? `hsl(227 97% 58% / ${0.13 * flash})` : "transparent",
          transition: "background-color 80ms linear",
        }}
      >
        <div className="space-y-2">
          {blocks.map((b, i) => (
            <BlockView key={i} block={b} caret={caret && i === last} />
          ))}
        </div>
      </div>
    </div>
  );
}

function BlockView({ block, caret }: { block: Block; caret: boolean }) {
  switch (block.type) {
    case "h":
      return (
        <div className="text-[1.25em] font-semibold text-black/85">
          {block.text}
          {caret ? <Caret /> : null}
        </div>
      );
    case "p":
      return (
        <div className="whitespace-pre-line">
          {block.text}
          {caret ? <Caret /> : null}
        </div>
      );
    case "ul": {
      const last = block.items.length - 1;
      return (
        <ul className="list-disc space-y-1 pl-[1.3em]">
          {block.items.map((it, i) => (
            <li key={i}>
              {it}
              {caret && i === last ? <Caret /> : null}
            </li>
          ))}
        </ul>
      );
    }
  }
}

export function Caret() {
  return (
    <span
      aria-hidden="true"
      className="ml-[1px] inline-block w-[2px] align-text-bottom"
      style={{
        height: "1.05em",
        marginBottom: "-0.12em",
        backgroundColor: "hsl(227 97% 58%)",
        animation: "olma-caret-blink 1.06s steps(1) infinite",
      }}
    />
  );
}
