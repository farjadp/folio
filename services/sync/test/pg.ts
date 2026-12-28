import { PGlite } from "@electric-sql/pglite";
import { readFileSync } from "node:fs";

/**
 * The real migration in an in-process Postgres. Only the parts of Supabase that it touches are imitated, with the same
 * generous default rights that Supabase gives, so a missing `revoke` shows. The real services: local.test.ts.
 */
const SUPABASE = `
create role anon; create role authenticated;
create schema auth; create schema storage;
grant usage on schema public, auth, storage to anon, authenticated;
alter default privileges in schema public grant all on tables to anon, authenticated;
alter default privileges in schema public grant all on functions to anon, authenticated;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.sub', true), '')::uuid $$;
create table storage.buckets (id text primary key, name text, public boolean, file_size_limit bigint);
create table storage.objects (bucket_id text, name text, metadata jsonb, primary key (bucket_id, name));
alter table storage.objects enable row level security;
grant all on storage.objects to anon, authenticated;
`;

export const ANA = "aaaaaaaa-0000-4000-8000-000000000001";
export const BEN = "bbbbbbbb-0000-4000-8000-000000000002";

export async function openDatabase() {
  const db = await PGlite.create();
  await db.exec(SUPABASE);
  await db.exec(readFileSync(new URL("../supabase/migrations/20261228000000_sync.sql", import.meta.url), "utf8"));
  await db.query("insert into auth.users values ($1), ($2)", [ANA, BEN]);
  /** Runs one statement with the rights of that person, or of a visitor who is not signed in. */
  const as = <T = Record<string, unknown>>(user: string | null, sql: string, args: unknown[] = []) =>
    db.transaction(async (tx) => {
      await tx.query("select set_config('request.jwt.sub', $1, true)", [user ?? ""]);
      await tx.exec(`set local role ${user ? "authenticated" : "anon"}`);
      return (await tx.query<T>(sql, args)).rows;
    });
  const call = async <T>(user: string | null, fn: string, ...args: unknown[]): Promise<T> => {
    const list = args.map((_, i) => `$${i + 1}`).join(", ");
    return (await as<{ r: T }>(user, `select public.${fn}(${list}) as r`, args))[0]!.r;
  };
  return { db, as, call };
}
