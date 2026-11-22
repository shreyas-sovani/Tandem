export function cx(...parts: Array<string | false | null | undefined>): string {
  return parts.filter((part): part is string => typeof part === "string" && part.length > 0).join(" ");
}

export const actionClass =
  "btn btn--primary inline-flex min-h-11 items-center justify-center rounded-full border border-tide bg-tide px-4 py-2 text-sm font-semibold text-tide-ink disabled:cursor-not-allowed disabled:opacity-55";

export const quietClass =
  "btn btn--secondary inline-flex min-h-11 items-center justify-center rounded-full border border-line bg-card px-4 py-2 text-sm font-semibold text-ink disabled:cursor-not-allowed disabled:opacity-55";
