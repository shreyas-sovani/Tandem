export function cx(...parts: Array<string | false | null | undefined>): string {
  return parts.filter((part): part is string => typeof part === "string" && part.length > 0).join(" ");
}

export const actionClass =
  "inline-flex min-h-11 items-center justify-center rounded-sm border border-ink bg-ink px-3 py-2 text-sm font-medium text-paper disabled:cursor-wait disabled:opacity-60";

export const quietClass =
  "inline-flex min-h-11 items-center justify-center rounded-sm border border-line bg-card px-3 py-2 text-sm text-ink disabled:cursor-wait disabled:opacity-60";
