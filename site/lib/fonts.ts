import { Inter, Maitree, Geist_Mono } from "next/font/google";

// Inter is the primary sans + display face. Variable font, so optical sizing and
// the full weight range come for free.
export const inter = Inter({
  variable: "--font-inter",
  subsets: ["latin"],
  display: "swap",
});

// Maitree — NOT a site display face (that's Inter). Loaded only so the macOS-app
// dashboard replica can render its serif stat numbers exactly (the app uses
// .font(.custom("Maitree", …))). Used via var(--font-maitree) inside OlmaDashboard.
export const maitree = Maitree({
  variable: "--font-maitree",
  subsets: ["latin"],
  weight: ["400", "500"],
  display: "swap",
});

export const geistMono = Geist_Mono({
  variable: "--font-geist-mono",
  subsets: ["latin"],
});
