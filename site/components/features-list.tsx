const FEATURES = [
  "Lightning fast transcription",
  "Smart formatting with AI",
  "Private and on-device",
  "Works in any text field",
  "One keystroke to dictate",
  "Supports 100+ languages",
];

type FeaturesListProps = {
  items?: string[];
  className?: string;
};

export function FeaturesList({ items = FEATURES, className }: FeaturesListProps) {
  return (
    <ul
      className={
        "font-sans font-medium text-[32px] leading-[1.15] tracking-[-0.01em] text-center text-[var(--color-fg)] space-y-4 " +
        (className ?? "")
      }
    >
      {items.map((feature, i) => (
        <li key={feature} style={{ opacity: 1 - (i / items.length) * 0.92 }}>
          {feature}
        </li>
      ))}
    </ul>
  );
}
