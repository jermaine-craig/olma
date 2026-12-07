import * as React from "react";
import { cva, type VariantProps } from "class-variance-authority";
import { cn } from "@/lib/utils";

// Ported from the Other Shapes design system.
const cardVariants = cva("rounded-2xl transition-colors", {
  variants: {
    variant: {
      default: "bg-card text-card-foreground",
      flat: "bg-secondary/75 dark:bg-secondary/50 text-secondary-foreground border-0",
      plain: "bg-card text-card-foreground border-0",
      outline: "border bg-card text-card-foreground",
      ghost: "border-0 bg-transparent",
    },
    size: {
      sm: "p-3 sm:p-4",
      md: "p-5 sm:p-6",
      lg: "p-7 sm:p-8",
    },
    shadow: {
      none: "",
      sm: "shadow-card-sm",
      md: "shadow-card",
    },
  },
  defaultVariants: {
    variant: "default",
    size: "md",
    shadow: "md",
  },
});

export interface CardProps
  extends React.HTMLAttributes<HTMLDivElement>,
    VariantProps<typeof cardVariants> {}

const Card = React.forwardRef<HTMLDivElement, CardProps>(
  ({ className, variant, size, shadow, ...props }, ref) => {
    const effectiveShadow =
      variant === "flat" || variant === "ghost" || variant === "plain" ? "none" : shadow;
    return (
      <div
        ref={ref}
        className={cn(cardVariants({ variant, size, shadow: effectiveShadow, className }))}
        {...props}
      />
    );
  }
);
Card.displayName = "Card";

const CardHeader = React.forwardRef<HTMLDivElement, React.HTMLAttributes<HTMLDivElement>>(
  ({ className, ...props }, ref) => (
    <div ref={ref} className={cn("flex flex-col gap-1.5 p-6", className)} {...props} />
  )
);
CardHeader.displayName = "CardHeader";

const CardTitle = React.forwardRef<HTMLHeadingElement, React.HTMLAttributes<HTMLHeadingElement>>(
  ({ className, ...props }, ref) => (
    <h3 ref={ref} className={cn("text--card-title", className)} {...props} />
  )
);
CardTitle.displayName = "CardTitle";

const CardDescription = React.forwardRef<
  HTMLParagraphElement,
  React.HTMLAttributes<HTMLParagraphElement>
>(({ className, ...props }, ref) => (
  <p ref={ref} className={cn("text--body-muted", className)} {...props} />
));
CardDescription.displayName = "CardDescription";

const CardContent = React.forwardRef<HTMLDivElement, React.HTMLAttributes<HTMLDivElement>>(
  ({ className, ...props }, ref) => <div ref={ref} className={cn(className)} {...props} />
);
CardContent.displayName = "CardContent";

const CardFooter = React.forwardRef<HTMLDivElement, React.HTMLAttributes<HTMLDivElement>>(
  ({ className, ...props }, ref) => (
    <div ref={ref} className={cn("flex items-center p-6 pt-0", className)} {...props} />
  )
);
CardFooter.displayName = "CardFooter";

export { Card, cardVariants, CardHeader, CardFooter, CardTitle, CardDescription, CardContent };
