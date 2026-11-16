"use client";

import { createContext, useContext, type ReactNode } from "react";

import type { DeploymentLoad } from "../deployment";
import type { PublicStatus } from "../protocol";

export type PreviewFlags = {
  hubPaused: boolean;
  routePaused: boolean;
  rpcError: boolean;
};

export const NO_PREVIEW: PreviewFlags = {
  hubPaused: false,
  routePaused: false,
  rpcError: false,
};

export type ShellValue = {
  deployment: DeploymentLoad;
  preview: PreviewFlags;
  status: PublicStatus;
  retryNow: () => void;
};

const ShellContext = createContext<ShellValue | null>(null);

export function ShellProvider({ value, children }: { value: ShellValue; children: ReactNode }) {
  return <ShellContext.Provider value={value}>{children}</ShellContext.Provider>;
}

export function useShell(): ShellValue {
  const value = useContext(ShellContext);
  if (!value) throw new Error("Shell context is missing");
  return value;
}
