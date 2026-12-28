import type { Connected, Job, Waiting } from "./jobs";

export type Message =
  | { ask: "open"; tab: { id: number; url?: string; title?: string } }
  | { ask: "again"; id: string }
  | { ask: "flush" }
  | { ask: "state" }
  | { ask: "drop"; sha256: string }
  | { ask: "connect"; code: string }
  | { ask: "disconnect" }
  | { ask: "language" };
export interface Answers {
  open: Job;
  again: boolean;
  flush: null;
  state: { server?: string; waiting: Waiting[] };
  drop: null;
  connect: Connected;
  disconnect: boolean;
  language: null;
}
export const ask = <M extends Message>(message: M): Promise<Answers[M["ask"]]> => chrome.runtime.sendMessage(message);
export const jobKey = (id: string) => `job/${id}`;
