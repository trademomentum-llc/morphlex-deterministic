import {
  bigint,
  index,
  int,
  json,
  mysqlEnum,
  mysqlTable,
  serial,
  text,
  timestamp,
  varchar,
} from "drizzle-orm/mysql-core";
import type { MorphlexAnalysis } from "@contracts/morphlex";

// Anonymous telemetry deliberately excludes transcripts, lexemes, and IP addresses.
export const parseRuns = mysqlTable("parse_runs", {
  id: serial("id").primaryKey(),
  status: mysqlEnum("status", ["valid", "invalid"]).notNull(),
  inputLength: int("input_length", { unsigned: true }).notNull(),
  tokenCount: int("token_count", { unsigned: true }).notNull(),
  statementCount: int("statement_count", { unsigned: true }).notNull(),
  durationMs: int("duration_ms", { unsigned: true }).notNull(),
  createdAt: timestamp("created_at").notNull().defaultNow(),
});

export const users = mysqlTable("users", {
  id: serial("id").primaryKey(),
  unionId: varchar("unionId", { length: 255 }).notNull().unique(),
  name: varchar("name", { length: 255 }),
  email: varchar("email", { length: 320 }),
  avatar: text("avatar"),
  role: mysqlEnum("role", ["user", "admin"]).default("user").notNull(),
  createdAt: timestamp("createdAt").defaultNow().notNull(),
  updatedAt: timestamp("updatedAt")
    .defaultNow()
    .notNull()
    .$onUpdate(() => new Date()),
  lastSignInAt: timestamp("lastSignInAt").defaultNow().notNull(),
});

export const savedAnalyses = mysqlTable(
  "morphlex_saved_analyses",
  {
    id: serial("id").primaryKey(),
    userId: bigint("user_id", { mode: "number", unsigned: true })
      .notNull()
      .references(() => users.id, { onDelete: "cascade" }),
    title: varchar("title", { length: 160 }).notNull(),
    transcript: text("transcript").notNull(),
    analysis: json("analysis").$type<MorphlexAnalysis>().notNull(),
    createdAt: timestamp("created_at").defaultNow().notNull(),
    updatedAt: timestamp("updated_at")
      .defaultNow()
      .notNull()
      .$onUpdate(() => new Date()),
  },
  (table) => [index("saved_analyses_user_created_idx").on(table.userId, table.createdAt)],
);

export type User = typeof users.$inferSelect;
export type InsertUser = typeof users.$inferInsert;
export type SavedAnalysis = typeof savedAnalyses.$inferSelect;
