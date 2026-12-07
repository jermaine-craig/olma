import * as React from "react";
import { Slot } from "@radix-ui/react-slot";
import { cva, type VariantProps } from "class-variance-authority";
import { cn } from "@/lib/utils";

// Ported from the Other Shapes design system. The `default` (CTA) variant reads
// the theme-aware --color-cta tokens: ink-on-ivory in light, white-on-ink in dark.
// Sizing/weight matched to Frontify's .ff-button: .875rem text, medium weight,
// .75rem 1rem padding, 2rem (pill) radius.
const buttonVariants = cva(
  "inline-flex items-center justify-center gap-2 whitespace-nowrap text-[0.875rem] font-normal leading-none transition-colors focus-visible:outline-none focus-visible:ring-[length:var(--ring-width)] focus-visible:ring-ring disabled:cursor-not-allowed [&_svg]:pointer-events-none [&_svg]:size-4 [&_svg]:shrink-0",
  {
    variants: {
      variant: {
        default:
          "rounded-full bg-[var(--color-cta)] text-[var(--color-cta-fg)] hover:not-disabled:opacity-90 disabled:opacity-50",
        outline:
          "rounded-xl border border-input bg-background hover:not-disabled:bg-accent/25 hover:not-disabled:text-accent-foreground disabled:opacity-50",
        secondary:
          "rounded-xl border border-input bg-transparent text-foreground hover:not-disabled:bg-foreground/5 disabled:opacity-50",
        flat: "rounded-xl bg-secondary text-secondary-foreground hover:not-disabled:bg-secondary/80 disabled:opacity-50",
        ghost:
          "rounded-xl text-muted-foreground hover:not-disabled:bg-foreground/5 hover:not-disabled:text-foreground disabled:opacity-50",
        link: "text-primary underline-offset-4 hover:not-disabled:underline disabled:opacity-50",
        accent:
          "rounded-xl bg-highlight text-primary-foreground hover:not-disabled:brightness-110 disabled:opacity-50",
      },
      size: {
        default: "px-4 py-3",
        sm: "px-3 py-2",
        lg: "px-8 py-4",
        icon: "size-10",
      },
    },
    defaultVariants: {
      variant: "default",
      size: "default",
    },
  }
);

export interface ButtonProps
  extends React.ButtonHTMLAttributes<HTMLButtonElement>,
    VariantProps<typeof buttonVariants> {
  asChild?: boolean;
}

const Button = React.forwardRef<HTMLButtonElement, ButtonProps>(
  ({ className, variant, size, asChild = false, ...props }, ref) => {
    const Comp = asChild ? Slot : "button";
    return (
      <Comp
        className={cn(buttonVariants({ variant, size, className }))}
        ref={ref}
        {...props}
      />
    );
  }
);
Button.displayName = "Button";

export { Button, buttonVariants };
