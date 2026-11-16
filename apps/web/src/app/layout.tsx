import type { Metadata } from "next";
import type { ReactNode } from "react";
import { Atkinson_Hyperlegible, IBM_Plex_Mono, Syne } from "next/font/google";
import { headers } from "next/headers";
import { cookieToInitialState } from "wagmi";

import { AppShell } from "../components/app-shell";
import { Providers } from "../components/providers";
import { loadPublished } from "../published";
import { wagmiConfig } from "../wagmi";
import "./globals.css";

const display = Syne({
  subsets: ["latin"],
  weight: ["500", "700", "800"],
  variable: "--font-syne",
  display: "swap",
});

const body = Atkinson_Hyperlegible({
  subsets: ["latin"],
  weight: ["400", "700"],
  variable: "--font-atkinson",
  display: "swap",
});

const mono = IBM_Plex_Mono({
  subsets: ["latin"],
  weight: ["400", "500"],
  variable: "--font-plex",
  display: "swap",
});

export const metadata: Metadata = {
  title: {
    default: "Tandem",
    template: "%s · Tandem",
  },
  description:
    "Cross-chain intents for test stablecoin tUSDC, settled by a Reactive contract on Lasna.",
};

export default async function RootLayout({ children }: { children: ReactNode }) {
  const headerList = await headers();
  const initialState = cookieToInitialState(wagmiConfig, headerList.get("cookie"));
  const deployment = await loadPublished();

  return (
    <html
      lang="en"
      className={`${display.variable} ${body.variable} ${mono.variable} h-full`}
    >
      <body className="min-h-full bg-paper font-body text-ink antialiased">
        <Providers initialState={initialState}>
          <AppShell deployment={deployment}>{children}</AppShell>
        </Providers>
      </body>
    </html>
  );
}
