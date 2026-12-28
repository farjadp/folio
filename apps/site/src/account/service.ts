/** What the account screens need from a server, and nothing more. No password anywhere: a code goes to the reader's address.
    It follows the sign-in and the limits of services/sync as they stood on 2026-12-28; the real service is written there, not here. */
export interface Account { email: string; since: string }
export interface Device { id: string; name: string; kind: "ipad" | "iphone" | "browser"; lastSeen: string; current: boolean }
export interface StorageUse { limit: number; books: number; notes: number }

export interface AccountService {
  /** A fake must say so on every screen. */
  readonly fake: boolean;
  current(): Promise<Account | undefined>;
  sendCode(email: string): Promise<void>;
  enter(email: string, code: string): Promise<Account>;
  leave(): Promise<void>;
  devices(): Promise<Device[]>;
  removeDevice(id: string): Promise<void>;
  storage(): Promise<StorageUse>;
  /** Removes the copy on the server. The account and every device's own library stay. */
  clearStorage(): Promise<void>;
  /** What the server knows about this account, as a file. Books and notes on the server are sealed, so they are not in it. */
  exportAccount(): Promise<Blob>;
  deleteAccount(): Promise<void>;
}

export type AccountProblem = "address" | "code" | "offline" | "signed-out";
export class AccountError extends Error {
  readonly problem: AccountProblem;
  constructor(problem: AccountProblem) {
    super(problem);
    this.problem = problem;
  }
}

/** No service exists yet, so a build for readers has none and its account pages say that accounts are not open.
    The fake is loaded only by the development server; the build drops this branch, and test/dist.test.ts checks that. */
export async function openAccountService(): Promise<AccountService | undefined> {
  if (import.meta.env.DEV) return (await import("./fake")).fakeAccountService();
  return undefined;
}
