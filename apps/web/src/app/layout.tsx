import type { Metadata, Viewport } from "next";
import type { ReactNode } from "react";
import localFont from "next/font/local";
import { headers } from "next/headers";
import Script from "next/script";
import { cookieToInitialState } from "wagmi";

import { AppShell } from "../components/app-shell";
import { Providers } from "../components/providers";
import { loadPublished } from "../published";
import { wagmiConfig } from "../wagmi";
import "./globals.css";

const manrope = localFont({
  src: "../../node_modules/@fontsource-variable/manrope/files/manrope-latin-wght-normal.woff2",
  weight: "200 800",
  variable: "--font-manrope",
  display: "swap",
});

const mono = localFont({
  src: "../../node_modules/@fontsource-variable/jetbrains-mono/files/jetbrains-mono-latin-wght-normal.woff2",
  weight: "100 800",
  variable: "--font-jetbrains",
  display: "swap",
});

export const metadata: Metadata = {
  title: {
    default: "Tandem",
    template: "%s · Tandem",
  },
  description:
    "Bridge test tUSDC between Base Sepolia and Unichain Sepolia through Lasna.",
  other: { "page-type": "software", "site-kind": "software" },
};

export const viewport: Viewport = { themeColor: "#eef0f3" };

const enterHero =
  "document.documentElement.classList.add('m-enter');setTimeout(()=>document.documentElement.classList.add('m-enter-done'),700)";

export default async function RootLayout({ children }: { children: ReactNode }) {
  const headerList = await headers();
  const initialState = cookieToInitialState(wagmiConfig, headerList.get("cookie"));
  const deployment = await loadPublished();

  return (
    <html
      lang="en"
      data-type="software"
      data-radius="sharp"
      data-buttons="pill"
      data-ground="sky"
      data-motion=""
      suppressHydrationWarning
      className={`${manrope.variable} ${mono.variable} h-full`}
    >
      <head>
        <link rel="stylesheet" href="/assets/taste/backgrounds/backgrounds.css" />
        <link rel="stylesheet" href="/assets/taste/motion/motion.css" />
        <script dangerouslySetInnerHTML={{ __html: enterHero }} />
      </head>
      <body className="min-h-full bg-ground font-body text-ink antialiased">
        <Providers initialState={initialState}>
          <AppShell deployment={deployment}>{children}</AppShell>
        </Providers>
        <Script type="module" src="/assets/taste/init.js" />
      </body>
    </html>
  );
}
