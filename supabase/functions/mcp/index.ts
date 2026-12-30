// mcp: CONECTR as an MCP server, for Claude, ChatGPT and other AI apps.
//
// The AI signs in through Supabase's OAuth 2.1 server (the user approves it
// on conectr.exosynk.com/oauth/consent) and every tool runs as that user,
// so RLS keeps it to their own rows. It reads the snapshots XPENC, PLANR,
// ExoMaps and FITNS handed CONECTR (`ai_snapshots`) and proposes changes
// (`ai_requests`) that happen only once the user accepts them on the phone,
// or allowed them beforehand in PLANR.
//
// Design: docs/superpowers/specs/2026-12-23-ai-mcp-design.md
//
// Deploy (verify_jwt off: withSupabase checks the token itself, and the
// OAuth discovery request arrives without one):
//   supabase functions deploy mcp --no-verify-jwt
// Clients connect to https://<ref>.supabase.co/functions/v1/mcp

import "jsr:@supabase/functions-js@2/edge-runtime.d.ts";
import { pipeline } from "npm:@supabase/middleware@1.0.0";
import {
  withOAuthProtectedResource,
  withSupabase,
} from "npm:@supabase/server@1.10.0";
import {
  createMcpHandler,
  McpServer,
} from "npm:@modelcontextprotocol/server@2.5.0";
import { z } from "npm:zod@4.6.7";
import {
  ACTIVITY_KINDS,
  age,
  type App,
  asExomaps,
  asFitns,
  asPlanr,
  asXpenc,
  budgetsOff,
  budgetSummary,
  checkBudget,
  checkBudgetCategory,
  checkFoodDay,
  checkTransaction,
  describeDays,
  describeTransaction,
  type ExomapsSnapshot,
  filterPlaces,
  filterTransactions,
  type FitnsSnapshot,
  foodSummary,
  isDay,
  type Json,
  metres,
  money,
  moreOff,
  type PlanrSnapshot,
  shortDay,
  suggestionsOff,
  summariseDays,
  summariseFood,
  summariseTrips,
  ToolError,
  totals,
  transactionSummary,
  unknownExercises,
  writeOff,
  type XpencSnapshot,
} from "./lib.ts";
import { XPENC_SUGGESTS } from "./xpenc.ts";
import { asksFirst, PLANR_READS, PLANR_SUGGESTS, suggest } from "./planr.ts";

interface Database {
  public: {
    Tables: {
      ai_snapshots: {
        Row: {
          user_id: string;
          app: App;
          data: Json;
          app_updated_at: string;
          uploaded_at: string;
        };
        Insert: {
          user_id?: string;
          app: App;
          data: Json;
          app_updated_at: string;
          uploaded_at?: string;
        };
        Update: { data?: Json; app_updated_at?: string; uploaded_at?: string };
        Relationships: [];
      };
      ai_requests: {
        Row: {
          id: string;
          user_id: string;
          app: App;
          action: string;
          payload: Json;
          summary: string;
          status: "pending" | "applied" | "rejected" | "failed" | "cancelled";
          result: Json | null;
          client_id: string | null;
          created_at: string;
          decided_at: string | null;
        };
        Insert: { app: App; action: string; payload: Json; summary: string };
        Update: Record<string, never>;
        Relationships: [];
      };
    };
    Views: Record<string, never>;
    Functions: {
      ai_request_decide: {
        Args: { p_id: string; p_status: string; p_result?: Json };
        Returns: Database["public"]["Tables"]["ai_requests"]["Row"];
      };
    };
    Enums: Record<string, never>;
    CompositeTypes: Record<string, never>;
  };
}

const VERSION = "0.3.0";

const INSTRUCTIONS =
  `CONECTR connects you to the user's XPENC (offline money manager), PLANR (offline planner: reminders, alarms, routines that switch things on the phone, and notes), ExoMaps (offline maps: saved places and location alarms, never live location) and FITNS (offline fitness: food, water, steps, sleep, weight and workouts).
- Reads come from a snapshot the apps upload through CONECTR; every answer says how old it is.
- You cannot change anything directly. propose_* tools queue a suggestion that the user accepts or rejects on their phone; say so when you use them, and check list_requests later for the outcome. Some the user allowed beforehand in PLANR or XPENC: those happen by themselves, and the answer says so.
- The phone fetches suggestions about every 15 minutes and whenever one of the apps is opened, so don't promise that something happens at once.
- For PLANR's alarms and routines, call planr_alarms or planr_routines first: they give the ids, and what a routine can use on this phone.
- When the user says what they ate, drank, weighed or trained, queue it with the matching propose_fitns_* tool. Estimate a food's calories and macros yourself if they don't give them.
- Coordinates are WGS84 lat/lon in degrees; distances in metres.
- XPENC has two kinds of budget: one limit per category, and the user's own named budgets ("2027"), each with its own categories and limits. They don't affect each other. To plan a new year or try something out, propose a new named budget; don't change the category ones unless asked.
- To add a category or two, use propose_xpenc_categories; it can give them their limits as well.
- Asked to design or set up a budget, or to sort out categories: look at xpenc_accounts (categories) and what was spent, agree on the plan with the user, then queue it once with propose_xpenc_budget_design. It makes the missing categories, the limits and a reusable template together.
- Money is in minor units (paise/cents) in *Minor fields; amount fields are formatted text. Dates are YYYY-MM-DD.
- Call get_status first if you're unsure what is shared.`;

const APPS: App[] = ["xpenc", "planr", "exomaps", "fitns"];

const NAMES: Record<App, string> = {
  xpenc: "XPENC",
  planr: "PLANR",
  exomaps: "ExoMaps",
  fitns: "FITNS",
};

const NOT_SHARED: Record<App, string> = {
  xpenc:
    'XPENC isn\'t shared with AI yet. In XPENC: Settings → CONECTR → "Let AI apps read" ("Share with AI through CONECTR" before XPENC 1.6.9), then open XPENC once.',
  planr:
    'PLANR isn\'t shared with AI yet. In PLANR: Settings → Connected apps → "Share with AI through CONECTR", then open PLANR once.',
  exomaps:
    'ExoMaps isn\'t shared with AI yet. In ExoMaps: Settings → CONECTR → "Share with AI apps", then open ExoMaps once.',
  fitns:
    'FITNS isn\'t shared with AI yet. In FITNS: Settings → CONECTR → "AI suggestions", then open FITNS once.',
};

function text(value: unknown) {
  return {
    content: [{
      type: "text" as const,
      text: typeof value === "string" ? value : JSON.stringify(value, null, 1),
    }],
  };
}

const READ = {
  readOnlyHint: true,
  destructiveHint: false,
  openWorldHint: false,
};
const PROPOSE = {
  readOnlyHint: false,
  destructiveHint: false,
  idempotentHint: false,
  openWorldHint: false,
};

/** The same for what can replace or delete something. */
const CHANGE = { ...PROPOSE, destructiveHint: true };

const day = z.string().describe("YYYY-MM-DD");

const handle = pipeline(
    [withOAuthProtectedResource(), withSupabase<Database>({ auth: "user" })],
    async (req, { supabase }) => {
      const now = Date.now();

      async function snapshot(
        app: App,
      ): Promise<{ data: unknown; note: string } | null> {
        const { data, error } = await supabase
          .from("ai_snapshots")
          .select("data, app_updated_at")
          .eq("app", app)
          .maybeSingle();
        if (error) {
          if (error.code === "42P01" || /does not exist/.test(error.message)) {
            throw new ToolError(
              "CONECTR for AI isn't set up on the server yet (ai_snapshots is missing).",
            );
          }
          throw new ToolError(error.message);
        }
        if (!data) return null;
        return {
          data: data.data,
          note: `${app.toUpperCase()} data as of ${
            age(Date.parse(data.app_updated_at), now)
          }`,
        };
      }

      async function xpenc(): Promise<{ s: XpencSnapshot; note: string }> {
        const got = await snapshot("xpenc");
        if (!got) throw new ToolError(NOT_SHARED.xpenc);
        const s = asXpenc(got.data);
        if (!s) {
          throw new ToolError(
            "XPENC's snapshot is in a format this server doesn't know. Update CONECTR's server.",
          );
        }
        return { s, note: got.note };
      }

      /** XPENC's snapshot, for a suggestion: only while the user allows them.
       * Without one the phone isn't listening for suggestions either. */
      async function xpencToSuggest(
        module: string,
        name: string,
      ): Promise<XpencSnapshot> {
        const { s } = await xpenc();
        const off = suggestionsOff(s) ?? writeOff(s, module, name);
        if (off) throw new ToolError(off);
        return s;
      }

      /** Whether XPENC asks the user before it does [action]. */
      const asks = (s: XpencSnapshot, action: string) =>
        !s.without?.includes(action);

      async function planr(): Promise<{ s: PlanrSnapshot; note: string }> {
        const got = await snapshot("planr");
        if (!got) throw new ToolError(NOT_SHARED.planr);
        const s = asPlanr(got.data);
        if (!s) {
          throw new ToolError(
            "PLANR's snapshot is in a format this server doesn't know. Update CONECTR's server.",
          );
        }
        return { s, note: got.note };
      }

      async function exomaps(): Promise<{ s: ExomapsSnapshot; note: string }> {
        const got = await snapshot("exomaps");
        if (!got) throw new ToolError(NOT_SHARED.exomaps);
        const s = asExomaps(got.data);
        if (!s) {
          throw new ToolError(
            "ExoMaps' snapshot is in a format this server doesn't know. Update CONECTR's server.",
          );
        }
        return { s, note: got.note.replace("EXOMAPS", "ExoMaps") };
      }

      /** FITNS's snapshot. Suggestions need it too: one switch in FITNS
       * covers both, and without it the phone isn't fetching them. */
      async function fitns(): Promise<{ s: FitnsSnapshot; note: string }> {
        const got = await snapshot("fitns");
        if (!got) throw new ToolError(NOT_SHARED.fitns);
        const s = asFitns(got.data);
        if (!s) {
          throw new ToolError(
            "FITNS's snapshot is in a format this server doesn't know. Update CONECTR's server.",
          );
        }
        return { s, note: got.note };
      }

      async function propose(
        app: App,
        action: string,
        payload: Json,
        summary: string,
        /** Whether the app asks the user before it does it. */
        asks = true,
      ) {
        const { data, error } = await supabase
          .from("ai_requests")
          .insert({ app, action, payload, summary })
          .select("id, status, created_at")
          .single();
        if (error) {
          if (/ai_requests_full/.test(error.message)) {
            throw new ToolError(
              "50 suggestions are already waiting on the phone. Ask the user to accept or reject some first.",
            );
          }
          if (/ai_requests_payload_size/.test(error.message)) {
            throw new ToolError(
              "That is too long for one suggestion (16 KB). Split it up.",
            );
          }
          throw new ToolError(error.message);
        }
        return text({
          queued: summary,
          requestId: data.id,
          status: data.status,
          next: asks
            ? `Waiting for the user to accept it in ${
              NAMES[app]
            } on their phone. Nothing has changed yet.`
            : app === "xpenc"
            ? "The user allowed this beforehand: XPENC adds it by itself the next time it's opened on their phone. Nothing has changed yet. A day's limit applies; past it, XPENC asks them."
            : `The user allowed this beforehand: ${
              NAMES[app]
            } does it by itself as soon as the phone has fetched it, and tells them. Nothing has changed yet.`,
        });
      }

      // Tool errors go back to the AI as readable results, not protocol errors.
      // deno-lint-ignore no-explicit-any
      const guard = <A>(fn: (args: A) => Promise<any>) => async (args: A) => {
        try {
          return await fn(args);
        } catch (e) {
          const msg = e instanceof ToolError
            ? e.message
            : `Something went wrong: ${(e as Error).message}`;
          if (!(e instanceof ToolError)) console.error("mcp tool failed", e);
          return { ...text(msg), isError: true };
        }
      };

      const handler = createMcpHandler(
        () => {
          const server = new McpServer({ name: "conectr", version: VERSION }, {
            instructions: INSTRUCTIONS,
          });

          // ── Status ────────────────────────────────────────────────────────

          server.registerTool(
            "get_status",
            {
              title: "What CONECTR shares",
              description:
                "Which apps share data with AI, how fresh it is, and how many suggestions wait on the phone.",
              inputSchema: z.object({}),
              annotations: READ,
            },
            guard(async () => {
              const { data: snaps, error } = await supabase.from("ai_snapshots")
                .select(
                  "app, app_updated_at, uploaded_at, canSuggest:data->canSuggest, sees:data->sees, without:data->without, writes:data->writes",
                );
              if (error) throw new ToolError(error.message);
              const { count } = await supabase
                .from("ai_requests")
                .select("id", { count: "exact", head: true })
                .eq("status", "pending");
              const apps = APPS.map((app) => {
                const s = snaps?.find((r) => r.app === app);
                return s
                  ? {
                    app,
                    shared: true,
                    // Only XPENC can turn them off, and only `false` means off.
                    canSuggest: s.canSuggest !== false,
                    dataAsOf: age(Date.parse(s.app_updated_at), now),
                    at: s.app_updated_at,
                    ...(s.sees && { youMaySee: s.sees }),
                    ...(s.writes && { mayWrite: s.writes }),
                    ...(s.without && { happensWithoutAsking: s.without }),
                  }
                  : { app, shared: false, howToShare: NOT_SHARED[app] };
              });
              return text({ apps, suggestionsWaitingOnPhone: count ?? 0 });
            }),
          );

          // ── XPENC reads ───────────────────────────────────────────────────

          server.registerTool(
            "xpenc_accounts",
            {
              title: "XPENC accounts and categories",
              description:
                "Every XPENC account with its balance, and every category with its id. Use the ids in other tools.",
              inputSchema: z.object({}),
              annotations: READ,
            },
            guard(async () => {
              const { s, note } = await xpenc();
              return text({
                note,
                accounts: s.accounts.map((a) => ({
                  id: a.id,
                  name: a.name,
                  type: a.type,
                  balance: money(a.balance, a.currency ?? s.currency),
                  balanceMinor: a.balance,
                })),
                categories: s.categories.map((c) => ({
                  id: c.id,
                  name: c.name,
                  kind: c.kind,
                  parent: c.parent ?? null,
                })),
              });
            }),
          );

          const txFilter = {
            from: day.optional().describe("First day, YYYY-MM-DD"),
            to: day.optional().describe("Last day, YYYY-MM-DD"),
            type: z.enum(["expense", "income", "transfer"]).optional(),
            accountId: z.number().int().optional(),
            categoryId: z.number().int().optional().describe(
              "Includes its sub-categories",
            ),
            search: z.string().max(80).optional().describe(
              "Matches payee, note, category and tags",
            ),
            minAmountMinor: z.number().int().optional(),
            maxAmountMinor: z.number().int().optional(),
          };

          server.registerTool(
            "xpenc_transactions",
            {
              title: "Find XPENC transactions",
              description:
                "Transactions matching the filters, newest first. The snapshot holds roughly the last 400 days.",
              inputSchema: z.object({
                ...txFilter,
                limit: z.number().int().min(1).max(500).default(50),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await xpenc();
              const found = filterTransactions(s, {
                ...a,
                minAmount: a.minAmountMinor,
                maxAmount: a.maxAmountMinor,
              });
              found.sort((x, y) => y.date.localeCompare(x.date) || y.id - x.id);
              return text({
                note,
                matched: found.length,
                shown: Math.min(found.length, a.limit),
                transactions: found.slice(0, a.limit).map((t) =>
                  describeTransaction(s, t)
                ),
              });
            }),
          );

          server.registerTool(
            "xpenc_spending",
            {
              title: "XPENC totals",
              description:
                "Totals of expenses (or income) grouped by category, month, day, account or payee. Transfers never count.",
              inputSchema: z.object({
                ...txFilter,
                type: z.enum(["expense", "income"]).default("expense"),
                groupBy: z.enum([
                  "category",
                  "month",
                  "day",
                  "account",
                  "payee",
                ]).default("category"),
                top: z.number().int().min(1).max(100).default(25),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await xpenc();
              const found = filterTransactions(s, {
                ...a,
                minAmount: a.minAmountMinor,
                maxAmount: a.maxAmountMinor,
              });
              const t = totals(s, found, a.groupBy);
              return text({
                note,
                type: a.type,
                from: a.from ?? "start of snapshot",
                to: a.to ?? "today",
                ...t,
                groups: t.groups.slice(0, a.top),
              });
            }),
          );

          server.registerTool(
            "xpenc_more",
            {
              title: "XPENC trips, investments, payees and monthly stats",
              description:
                "Trips and events with their budget and spend, what the user holds and its last price, payees with totals, and money in and out for each of the last 12 budget months. Only what the user shares.",
              inputSchema: z.object({
                include: z.array(
                  z.enum(["trips", "investments", "payees", "stats"]),
                ).optional().describe("Leave out for everything"),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await xpenc();
              const m = (n: number) => money(n, s.currency);
              const cat = new Map(s.categories.map((c) => [c.id, c.name]));
              const parts = {
                trips: () =>
                  s.trips?.map((t) => ({
                    ...t,
                    budget: t.budget != null ? m(t.budget) : null,
                    spent: m(t.spent),
                  })),
                investments: () =>
                  s.investments?.map((h) => ({
                    ...h,
                    realizedPnl: m(h.realizedPnl),
                    cost: m(Math.round(h.quantity * h.buyPrice * 100)),
                    value: m(Math.round(h.quantity * h.currentPrice * 100)),
                  })),
                payees: () =>
                  s.payees?.map((p) => ({
                    ...p,
                    paid: m(p.paid),
                    received: m(p.received),
                  })),
                stats: () =>
                  s.stats?.map((x) => ({
                    ...x,
                    income: m(x.income),
                    expense: m(x.expense),
                    byCategory: x.byCategory.map((c) => ({
                      category: cat.get(c.categoryId) ?? `#${c.categoryId}`,
                      spent: m(c.spent),
                    })),
                  })),
              };
              const want = a.include ??
                (["trips", "investments", "payees", "stats"] as const);
              return text({
                note,
                ...Object.fromEntries(
                  want.map((k) => [
                    k,
                    parts[k]() ?? moreOff(s),
                  ]),
                ),
              });
            }),
          );

          server.registerTool(
            "xpenc_plans",
            {
              title: "XPENC budgets, Auto rules, loans, goals and people",
              description:
                "Budgets with what's spent, Auto rules (recurring bills, EMIs, income), loans, savings goals, and what people owe or are owed.",
              inputSchema: z.object({
                include: z.array(
                  z.enum(["budgets", "autoRules", "loans", "goals", "people"]),
                ).optional()
                  .describe("Leave out for everything"),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await xpenc();
              const want = new Set(
                a.include ??
                  ["budgets", "autoRules", "loans", "goals", "people"],
              );
              const cat = new Map(s.categories.map((c) => [c.id, c.name]));
              const acc = new Map(s.accounts.map((c) => [c.id, c.name]));
              const m = (n: number) => money(n, s.currency);
              return text({
                note,
                ...(want.has("budgets") && {
                  budgets: (s.budgets ?? []).map((b) => ({
                    categoryId: b.categoryId,
                    category: cat.get(b.categoryId) ?? `#${b.categoryId}`,
                    period: b.period,
                    budget: m(b.amount),
                    spent: m(b.spent),
                    left: m(b.amount - b.spent),
                    used: b.amount
                      ? `${Math.round((b.spent / b.amount) * 100)}%`
                      : "—",
                  })),
                  ownBudgets: (s.ownBudgets ?? []).map((b) => ({
                    id: b.id,
                    name: b.name,
                    period: b.startDate
                      ? `${b.startDate} to ${b.endDate}${
                        b.renewsMonthly ? ", limits per month" : ""
                      }`
                      : "monthly",
                    total: m(b.amount),
                    spent: m(b.spent),
                    left: m(b.amount - b.spent),
                    alertLevels: b.alertLevels,
                    note: b.note,
                    categories: b.categories.map((c) => ({
                      categoryId: c.categoryId,
                      category: cat.get(c.categoryId) ?? `#${c.categoryId}`,
                      limit: c.limit != null ? m(c.limit) : null,
                      spent: m(c.spent),
                    })),
                  })),
                }),
                ...(want.has("autoRules") && {
                  autoRules: (s.autoRules ?? []).map((r) => ({
                    id: r.id,
                    name: r.name,
                    kind: r.kind,
                    amount: m(r.amount),
                    frequency: r.frequency,
                    nextDue: r.nextDue,
                    from: acc.get(r.accountId),
                    ...(r.toAccountId != null &&
                      { into: acc.get(r.toAccountId) }),
                    active: r.active,
                  })),
                }),
                ...(want.has("loans") && {
                  loans: (s.loans ?? []).map((l) => ({
                    ...l,
                    outstanding: m(l.outstanding),
                    ...(l.emi != null && { emi: m(l.emi) }),
                  })),
                }),
                ...(want.has("goals") && {
                  goals: (s.goals ?? []).map((g) => ({
                    name: g.name,
                    saved: m(g.saved),
                    target: m(g.target),
                    progress: g.target
                      ? `${Math.round((g.saved / g.target) * 100)}%`
                      : "—",
                    targetDate: g.targetDate ?? null,
                  })),
                }),
                ...(want.has("people") && {
                  people: (s.people ?? []).map((p) => ({
                    id: p.id,
                    name: p.name,
                    [p.balance >= 0 ? "owesYou" : "youOwe"]: m(
                      Math.abs(p.balance),
                    ),
                    due: p.due ?? null,
                  })),
                }),
              });
            }),
          );

          server.registerTool(
            "xpenc_dues",
            {
              title: "What's due in XPENC",
              description:
                "Upcoming and overdue bills, EMIs, card bills, cash reminders and money lent or borrowed.",
              inputSchema: z.object({
                days: z.number().int().min(1).max(62).default(30).describe(
                  "How far ahead",
                ),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await xpenc();
              const until = new Date(now + a.days * 86400000).toISOString()
                .slice(0, 10);
              return text({
                note,
                dues: (s.dues ?? []).filter((d) => d.due <= until),
              });
            }),
          );

          // ── PLANR reads ───────────────────────────────────────────────────

          for (const tool of PLANR_READS) {
            server.registerTool(
              tool.name,
              {
                title: tool.title,
                description: tool.description,
                inputSchema: tool.input,
                annotations: READ,
              },
              guard(async (a: Record<string, unknown>) => {
                const { s, note } = await planr();
                return text({ note, ...tool.read(s, a) });
              }),
            );
          }

          // ── Suggestions ───────────────────────────────────────────────────

          server.registerTool(
            "list_requests",
            {
              title: "Suggestions sent to the phone",
              description:
                "Changes proposed through CONECTR and what the user did with them.",
              inputSchema: z.object({
                status: z.enum([
                  "pending",
                  "applied",
                  "rejected",
                  "failed",
                  "cancelled",
                  "all",
                ]).default("all"),
                limit: z.number().int().min(1).max(100).default(20),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              let q = supabase
                .from("ai_requests")
                .select(
                  "id, app, action, summary, status, result, created_at, decided_at",
                )
                .order("created_at", { ascending: false })
                .limit(a.limit);
              if (a.status !== "all") q = q.eq("status", a.status);
              const { data, error } = await q;
              if (error) throw new ToolError(error.message);
              return text({ requests: data });
            }),
          );

          server.registerTool(
            "cancel_request",
            {
              title: "Withdraw a suggestion",
              description:
                "Withdraws a suggestion the user hasn't answered yet.",
              inputSchema: z.object({ requestId: z.string().uuid() }),
              annotations: { ...PROPOSE, idempotentHint: true },
            },
            guard(async (a) => {
              const { error } = await supabase.rpc("ai_request_decide", {
                p_id: a.requestId,
                p_status: "cancelled",
              });
              if (error) {
                throw new ToolError(
                  /not_pending/.test(error.message)
                    ? "That suggestion was already answered or withdrawn."
                    : error.message,
                );
              }
              return text({ cancelled: a.requestId });
            }),
          );

          server.registerTool(
            "propose_xpenc_transaction",
            {
              title: "Suggest an XPENC transaction",
              description:
                "Queues an expense, income or transfer for the user to accept in XPENC. Get account and category ids from xpenc_accounts first.",
              inputSchema: z.object({
                type: z.enum(["expense", "income", "transfer"]),
                amountMinor: z.number().int().positive().describe(
                  "In paise/cents of the account's own currency: ₹450 is 45000",
                ),
                date: day,
                accountId: z.number().int(),
                toAccountId: z.number().int().optional().describe(
                  "Transfers only",
                ),
                categoryId: z.number().int().optional(),
                payee: z.string().max(80).optional(),
                note: z.string().max(300).optional(),
              }),
              annotations: PROPOSE,
            },
            guard(async (a) => {
              const s = await xpencToSuggest("transactions", "Transactions");
              const p = { ...a, amount: a.amountMinor };
              const bad = checkTransaction(s, p);
              if (bad) throw new ToolError(bad);
              const { amountMinor: _drop, ...rest } = a;
              return propose(
                "xpenc",
                "add_transaction",
                {
                  ...rest,
                  amount: a.amountMinor,
                },
                transactionSummary(s, p),
                asks(s, "add_transaction"),
              );
            }),
          );

          server.registerTool(
            "propose_xpenc_reminder",
            {
              title: "Suggest an XPENC payment reminder",
              description:
                "Queues a cash reminder (pay or collect money by a date) for the user to accept in XPENC.",
              inputSchema: z.object({
                title: z.string().min(1).max(60),
                direction: z.enum(["pay", "receive"]),
                dueDate: day,
                amountMinor: z.number().int().positive().optional(),
                notifyDaysBefore: z.number().int().min(0).max(7).default(1),
              }),
              annotations: PROPOSE,
            },
            guard(async (a) => {
              if (!isDay(a.dueDate)) {
                throw new ToolError("dueDate must be YYYY-MM-DD");
              }
              const s = await xpencToSuggest("dues", "Upcoming dues");
              const cur = s.currency;
              const amt = a.amountMinor != null
                ? ` ${money(a.amountMinor, cur)}`
                : "";
              const verb = a.direction === "pay" ? "Pay" : "Collect";
              return propose(
                "xpenc",
                "add_reminder",
                {
                  title: a.title,
                  direction: a.direction,
                  dueDate: a.dueDate,
                  notifyDaysBefore: a.notifyDaysBefore,
                  ...(a.amountMinor != null && { amount: a.amountMinor }),
                },
                `Reminder: ${verb}${amt} — ${a.title}, by ${
                  shortDay(a.dueDate)
                }`,
                asks(s, "add_reminder"),
              );
            }),
          );

          /** XPENC's snapshot, for a budget change. */
          const xpencToBudget = async () => {
            const s = await xpencToSuggest("budgets", "Budgets");
            const off = budgetsOff(s);
            if (off) throw new ToolError(off);
            return s;
          };
          const alertLevels = z.array(z.number().int().min(1).max(100)).max(10)
            .optional().describe("Percent used to alert at, such as [80, 100]");

          server.registerTool(
            "propose_xpenc_budget",
            {
              title: "Suggest one of the user's own XPENC budgets",
              description:
                'Queues a new named budget ("2027") or, with id, a change to one, for the user to accept in XPENC. In a change, only what you give changes. Ids come from xpenc_plans (budgets) and xpenc_accounts (categories). Never touches the per-category budgets.',
              inputSchema: z.object({
                id: z.number().int().optional().describe(
                  "The budget to change; leave out for a new one",
                ),
                name: z.string().trim().min(1).max(60).optional(),
                categories: z.array(z.object({
                  categoryId: z.number().int(),
                  limitMinor: z.number().int().positive().optional(),
                })).max(100).optional().describe(
                  "Categories to add, or to give a new limit. A main category includes its sub-categories: don't list both",
                ),
                removeCategoryIds: z.array(z.number().int()).max(100)
                  .optional(),
                totalMinor: z.number().int().positive().optional().describe(
                  "One limit over everything. Leave out to use the sum of the limits",
                ),
                everyMonth: z.boolean().optional().describe(
                  "Runs every month, without dates. That's what a new one does unless it has dates",
                ),
                startDate: day.optional(),
                endDate: day.optional(),
                renewsMonthly: z.boolean().optional().describe(
                  "With dates: true if the limits are per month (a monthly budget for 2027), false if they're for all the dates together",
                ),
                alertLevels,
                note: z.string().max(200).optional(),
              }),
              annotations: CHANGE,
            },
            guard(async (a) => {
              const s = await xpencToBudget();
              const { totalMinor, categories, ...rest } = a;
              const p = {
                ...rest,
                ...(totalMinor != null && { amount: totalMinor }),
                ...(categories && {
                  categories: categories.map((c) => ({
                    categoryId: c.categoryId,
                    ...(c.limitMinor != null && { limit: c.limitMinor }),
                  })),
                }),
              };
              const bad = checkBudget(s, p);
              if (bad) throw new ToolError(bad);
              const action = a.id == null ? "add_budget" : "update_budget";
              return propose(
                "xpenc",
                action,
                p,
                budgetSummary(s, p),
                asks(s, action),
              );
            }),
          );

          server.registerTool(
            "propose_xpenc_category_budget",
            {
              title: "Suggest a category's monthly budget in XPENC",
              description:
                "Queues a new monthly limit for one category, for the user to accept in XPENC. Replaces the limit it has now.",
              inputSchema: z.object({
                categoryId: z.number().int(),
                amountMinor: z.number().int().positive(),
                alertLevels,
                note: z.string().max(200).optional(),
              }),
              annotations: CHANGE,
            },
            guard(async (a) => {
              const s = await xpencToBudget();
              const bad = checkBudgetCategory(s, a.categoryId);
              if (bad) throw new ToolError(bad);
              const { amountMinor, ...rest } = a;
              const name = s.categories.find((c) => c.id === a.categoryId)!
                .name;
              return propose(
                "xpenc",
                "set_category_budget",
                { ...rest, amount: amountMinor },
                `Set the ${name} budget to ${money(amountMinor, s.currency)}`,
                asks(s, "set_category_budget"),
              );
            }),
          );

          for (const tool of XPENC_SUGGESTS) {
            server.registerTool(
              tool.name,
              {
                title: tool.title,
                description:
                  `${tool.description} The user accepts it in XPENC first, unless they allowed it beforehand.`,
                inputSchema: tool.input,
                annotations: tool.changes ? CHANGE : PROPOSE,
              },
              guard(async (a: Record<string, unknown>) => {
                const s = await xpencToSuggest(tool.module, tool.moduleName);
                const { payload, summary } = tool.make(s, a);
                return await propose(
                  "xpenc",
                  tool.action,
                  payload as Json,
                  summary.slice(0, 300),
                  asks(s, tool.action),
                );
              }),
            );
          }

          for (const tool of PLANR_SUGGESTS) {
            server.registerTool(
              tool.name,
              {
                title: tool.title,
                description: tool.description,
                inputSchema: tool.input,
                annotations: tool.changes ? CHANGE : PROPOSE,
              },
              guard(async (a: Record<string, unknown>) => {
                // Only while PLANR shares: without a snapshot CONECTR isn't
                // fetching PLANR's suggestions, so this would wait for nobody.
                const { s } = await planr();
                const made = suggest(tool, s, a, now);
                return await propose(
                  "planr",
                  made.action,
                  made.payload,
                  made.summary,
                  asksFirst(s, made),
                );
              }),
            );
          }

          // ── ExoMaps ───────────────────────────────────────────────────────

          server.registerTool(
            "exomaps_places",
            {
              title: "Find ExoMaps saved places",
              description:
                "The user's saved places (name, list, note, lat/lon). Give `near` to sort by distance from a point.",
              inputSchema: z.object({
                search: z.string().max(80).optional(),
                list: z.string().max(40).optional().describe(
                  'e.g. "Home", "Work", "Favourites"',
                ),
                near: z.object({
                  lat: z.number().min(-90).max(90),
                  lon: z.number().min(-180).max(180),
                  radiusM: z.number().positive().max(500000).optional(),
                }).optional(),
                limit: z.number().int().min(1).max(200).default(50),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await exomaps();
              const found = filterPlaces(s, a);
              return text({
                note,
                matched: found.length,
                places: found.slice(0, a.limit),
              });
            }),
          );

          server.registerTool(
            "exomaps_alarms",
            {
              title: "List ExoMaps location alarms",
              description:
                "Alarms that ring when the user arrives at (enter) or leaves (leave) a place, checked on the phone by GPS.",
              inputSchema: z.object({
                status: z.enum(["on", "off", "all"]).default("all"),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await exomaps();
              const alarms = s.alarms.filter((x) =>
                a.status === "all" || (a.status === "on") === x.enabled
              );
              return text({
                note,
                alarms: alarms.map((x) => ({
                  ...x,
                  rings: `${
                    x.trigger === "enter" ? "on arriving within" : "on leaving"
                  } ${metres(x.radiusM)}, ${describeDays(x.repeatDays)}`,
                })),
              });
            }),
          );

          server.registerTool(
            "exomaps_trips",
            {
              title: "List ExoMaps trips",
              description:
                "Trips the user recorded or navigated in ExoMaps: date, how (Car, Motorbike, Cycle, Walk, Ride), distance, moving time, top and average speed, with totals. Numbers only: no routes or places. Only there if the user turned on trip stats in ExoMaps. Dates are YYYY-MM-DD.",
              inputSchema: z.object({
                from: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
                to: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
                mode: z.string().max(20).optional(),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await exomaps();
              if (!s.trips) {
                throw new ToolError(
                  "ExoMaps isn't sharing trip stats. In ExoMaps: Settings → Share with AI apps → Include trip stats.",
                );
              }
              return text({
                note,
                ...summariseTrips(s, {
                  fromMs: a.from ? Date.parse(a.from) : undefined,
                  toMs: a.to ? Date.parse(a.to) + 86400000 : undefined,
                  mode: a.mode,
                }),
              });
            }),
          );

          server.registerTool(
            "propose_exomaps_place",
            {
              title: "Suggest an ExoMaps saved place",
              description:
                "Queues a place for the user to save in ExoMaps. Only use coordinates you are sure of.",
              inputSchema: z.object({
                name: z.string().min(1).max(120),
                lat: z.number().min(-90).max(90),
                lon: z.number().min(-180).max(180),
                list: z.string().max(40).optional(),
                note: z.string().max(1000).optional(),
              }),
              annotations: PROPOSE,
            },
            guard(async (a) =>
              await propose("exomaps", "add_place", {
                name: a.name,
                lat: a.lat,
                lon: a.lon,
                ...(a.list && { list: a.list }),
                ...(a.note && { note: a.note }),
              }, `Save place: ${a.name}${a.list ? ` (${a.list})` : ""}`)
            ),
          );

          server.registerTool(
            "propose_exomaps_alarm",
            {
              title: "Suggest an ExoMaps location alarm",
              description:
                "Queues an alarm that rings when the user arrives at (enter) or leaves (leave) a place. Give `placeId` from exomaps_places, or lat/lon.",
              inputSchema: z.object({
                placeId: z.string().max(64).optional(),
                lat: z.number().min(-90).max(90).optional(),
                lon: z.number().min(-180).max(180).optional(),
                label: z.string().min(1).max(120).optional(),
                radiusM: z.number().min(100).max(20000).default(500),
                trigger: z.enum(["enter", "leave"]).default("enter"),
                repeatDays: z.array(z.number().int().min(1).max(7)).max(7)
                  .optional().describe(
                    "1 = Monday … 7 = Sunday; leave out for once",
                  ),
                note: z.string().max(500).optional(),
              }),
              annotations: PROPOSE,
            },
            guard(async (a) => {
              let label = a.label;
              if (a.placeId) {
                const { s } = await exomaps();
                const p = s.places.find((p) => p.id === a.placeId);
                if (!p) {
                  throw new ToolError(
                    `No saved place with id ${a.placeId}: call exomaps_places for the ids.`,
                  );
                }
                label ??= p.name;
              } else if (a.lat == null || a.lon == null) {
                throw new ToolError("Give placeId, or lat and lon.");
              }
              if (!label) throw new ToolError("Give the alarm a label.");
              const payload = {
                label,
                ...(a.placeId
                  ? { placeId: a.placeId }
                  : { lat: a.lat!, lon: a.lon! }),
                radiusM: a.radiusM,
                trigger: a.trigger,
                ...(a.repeatDays?.length && { repeatDays: a.repeatDays }),
                ...(a.note && { note: a.note }),
              };
              return await propose(
                "exomaps",
                "add_alarm",
                payload,
                `Location alarm: ${label}, ${
                  a.trigger === "enter" ? "on arriving within" : "on leaving"
                } ${metres(a.radiusM)}, ${describeDays(a.repeatDays)}`,
              );
            }),
          );

          server.registerTool(
            "propose_exomaps_alarm_change",
            {
              title: "Suggest turning an ExoMaps alarm on, off or removing it",
              description: "Ids from exomaps_alarms.",
              inputSchema: z.object({
                id: z.string().max(64),
                change: z.enum(["on", "off", "remove"]),
              }),
              annotations: PROPOSE,
            },
            guard(async (a) => {
              const { s } = await exomaps();
              const alarm = s.alarms.find((x) => x.id === a.id);
              if (!alarm) {
                throw new ToolError(
                  `No alarm with id ${a.id}: call exomaps_alarms for the ids.`,
                );
              }
              if (a.change === "remove") {
                return await propose(
                  "exomaps",
                  "remove_alarm",
                  { id: a.id },
                  `Remove alarm: ${alarm.label}`,
                );
              }
              return await propose(
                "exomaps",
                "set_alarm_enabled",
                { id: a.id, enabled: a.change === "on" },
                `Turn ${a.change} alarm: ${alarm.label}`,
              );
            }),
          );

          // ── FITNS ─────────────────────────────────────────────────────────

          server.registerTool(
            "fitns_days",
            {
              title: "FITNS goals and days",
              description:
                "The user's daily goals, and each day's steps, calories eaten, protein, water and sleep for up to the last 30 days, with averages. 0 means nothing was logged, and a goal that's null isn't set. The newest day isn't over yet.",
              inputSchema: z.object({
                from: day.optional(),
                to: day.optional(),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await fitns();
              return text({ note, goals: s.goals, ...summariseDays(s, a) });
            }),
          );

          server.registerTool(
            "fitns_food",
            {
              title: "FITNS food log",
              description:
                "What the user ate in the last two weeks: each food with its meal, serving, calories and macros, newest first, and what each day adds up to.",
              inputSchema: z.object({
                from: day.optional(),
                to: day.optional(),
                meal: z.enum(["breakfast", "lunch", "dinner", "snacks"])
                  .optional(),
                search: z.string().max(80).optional(),
                limit: z.number().int().min(1).max(600).default(100),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await fitns();
              const { foods, perDay } = summariseFood(s, a);
              return text({
                note,
                goals: s.goals,
                perDay,
                matched: foods.length,
                foods: foods.slice(0, a.limit),
              });
            }),
          );

          server.registerTool(
            "fitns_training",
            {
              title: "FITNS workouts, walks, rides and weight",
              description:
                "Recent workouts (sets and volume), activities (walks, runs, bike rides and sport, typed in or logged by the phone itself), trips and body weight, newest first. Trips are the GPS numbers, without the route, of walks and rides recorded in ExoMaps. Recent ones are in activities too, so don't add the two up.",
              inputSchema: z.object({
                from: day.optional(),
                to: day.optional(),
                include: z.array(
                  z.enum(["workouts", "activities", "trips", "weights"]),
                ).optional().describe("Leave out for everything"),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await fitns();
              const want = new Set(
                a.include ?? ["workouts", "activities", "trips", "weights"],
              );
              const during = <T extends { date: string }>(rows: T[] = []) =>
                rows.filter((r) =>
                  (!a.from || r.date >= a.from) && (!a.to || r.date <= a.to)
                );
              return text({
                note,
                trainingDaysPerWeekGoal: s.goals.trainingDaysPerWeek ?? null,
                ...(want.has("workouts") && { workouts: during(s.workouts) }),
                ...(want.has("activities") &&
                  { activities: during(s.activities) }),
                ...(want.has("trips") && { trips: during(s.trips) }),
                ...(want.has("weights") && {
                  weights: during(s.weights),
                  weightGoal: s.goals.weight ?? null,
                  targetWeightKg: s.goals.targetWeightKg ?? null,
                }),
              });
            }),
          );

          server.registerTool(
            "fitns_routines",
            {
              title: "FITNS routines and exercise names",
              description:
                "The user's routines, and the exercises FITNS knows. A routine you propose must use these names.",
              inputSchema: z.object({
                search: z.string().max(80).optional().describe(
                  'Only exercises with this in the name, e.g. "squat"',
                ),
              }),
              annotations: READ,
            },
            guard(async (a) => {
              const { s, note } = await fitns();
              const q = a.search?.trim().toLowerCase();
              return text({
                note,
                routines: s.routines ?? [],
                exercises: (s.exercises ?? []).filter((n) =>
                  !q || n.toLowerCase().includes(q)
                ),
              });
            }),
          );

          server.registerTool(
            "propose_fitns_food",
            {
              title: "Suggest a food for the FITNS log",
              description:
                "Queues something the user ate for their food log, to accept in FITNS. Use it whenever they say so (\"I had an ice cream\"). One call per food; a dish is one food. Estimate calories and macros for the amount they had if they don't know them, and tell them it's an estimate.",
              inputSchema: z.object({
                name: z.string().trim().min(1).max(80),
                kcal: z.number().min(0).max(5000).describe(
                  "For the whole amount eaten",
                ),
                proteinG: z.number().min(0).max(500).optional(),
                carbsG: z.number().min(0).max(1000).optional(),
                fatG: z.number().min(0).max(500).optional(),
                serving: z.string().trim().max(40).optional().describe(
                  'How much, e.g. "2 scoops" or "150 g"',
                ),
                meal: z.enum(["breakfast", "lunch", "dinner", "snacks"])
                  .optional().describe("Leave out to go by the time of day"),
                date: day.optional().describe(
                  "Leave out for today; at most 7 days back",
                ),
              }),
              annotations: PROPOSE,
            },
            guard(async (a) => {
              await fitns();
              const bad = checkFoodDay(a.date, now);
              if (bad) throw new ToolError(bad);
              return await propose("fitns", "add_food", a, foodSummary(a));
            }),
          );

          server.registerTool(
            "propose_fitns_water",
            {
              title: "Suggest water for the FITNS log",
              description:
                "Queues water the user drank just now, to accept in FITNS. A glass is about 250 ml.",
              inputSchema: z.object({ ml: z.number().int().min(10).max(5000) }),
              annotations: PROPOSE,
            },
            guard(async (a) => {
              await fitns();
              return await propose(
                "fitns",
                "add_water",
                { ml: a.ml },
                `Add ${a.ml} ml of water`,
              );
            }),
          );

          server.registerTool(
            "propose_fitns_weight",
            {
              title: "Suggest a body weight for FITNS",
              description:
                "Queues a weight the user just measured, to accept in FITNS.",
              inputSchema: z.object({
                kg: z.number().min(25).max(350).describe(
                  "Kilograms: 1 lb is 0.4536 kg",
                ),
              }),
              annotations: PROPOSE,
            },
            guard(async (a) => {
              await fitns();
              const kg = Math.round(a.kg * 10) / 10;
              return await propose(
                "fitns",
                "add_weight",
                { kg },
                `Add your weight: ${kg} kg`,
              );
            }),
          );

          server.registerTool(
            "propose_fitns_activity",
            {
              title: "Suggest an activity for FITNS",
              description:
                "Queues a walk, run, swim, game or other activity the user just did, to accept in FITNS. Walks, runs and bike rides can log themselves there: look at fitns_training first, and don't suggest one it already has.",
              inputSchema: z.object({
                kind: z.enum(ACTIVITY_KINDS),
                minutes: z.number().int().min(1).max(1440),
                kcal: z.number().int().min(0).max(10000).optional().describe(
                  "Only if they know it; FITNS works it out from their weight",
                ),
                distanceM: z.number().int().min(0).max(500000).optional(),
              }),
              annotations: PROPOSE,
            },
            guard(async (a) => {
              await fitns();
              return await propose(
                "fitns",
                "add_activity",
                a,
                `Add ${a.kind}, ${a.minutes} min${
                  a.distanceM ? `, ${metres(a.distanceM)}` : ""
                }`,
              );
            }),
          );

          server.registerTool(
            "propose_fitns_routine",
            {
              title: "Suggest a workout routine for FITNS",
              description:
                "Queues a routine the user can start in FITNS once they accept it. Exercise names must be FITNS's own: look them up with fitns_routines.",
              inputSchema: z.object({
                name: z.string().trim().min(1).max(60),
                exercises: z.array(z.object({
                  name: z.string().trim().min(1).max(80),
                  sets: z.number().int().min(1).max(20).default(3),
                  reps: z.number().int().min(1).max(200).optional().describe(
                    "Leave out for exercises done for time",
                  ),
                  restSeconds: z.number().int().min(0).max(900).optional(),
                })).min(1).max(30),
              }),
              annotations: PROPOSE,
            },
            guard(async (a) => {
              const { s } = await fitns();
              const unknown = unknownExercises(
                s,
                a.exercises.map((e) => e.name),
              );
              if (unknown.length) {
                throw new ToolError(
                  "FITNS doesn't have these exercises, so nothing was queued. " +
                    unknown.map((u) =>
                      `"${u.name}"${
                        u.didYouMean.length
                          ? ` (close: ${u.didYouMean.join(", ")})`
                          : ""
                      }`
                    ).join("; ") +
                    ". Use the names from fitns_routines.",
                );
              }
              const n = a.exercises.length;
              return await propose(
                "fitns",
                "add_routine",
                a,
                `New routine: ${a.name}, ${n} exercise${n === 1 ? "" : "s"}`,
              );
            }),
          );

          server.registerTool(
            "propose_fitns_tip",
            {
              title: "Send advice to the FITNS home screen",
              description:
                "Queues one short piece of advice for the FITNS home screen: what to eat next, or whether to train or rest. Read fitns_days first so it fits their day. Practical and kind; no medical advice.",
              inputSchema: z.object({
                text: z.string().trim().min(3).max(240),
              }),
              annotations: PROPOSE,
            },
            guard(async (a) => {
              await fitns();
              return await propose(
                "fitns",
                "add_tip",
                { text: a.text },
                `Tip: ${a.text}`,
              );
            }),
          );

          return server;
        },
        { onerror: (error) => console.error("MCP request failed", error) },
      );
      return await handler.fetch(req);
    },
  );

// GET …/mcp/version says which version is live, without signing in: after a
// deploy it's the only way to tell from outside. Raise VERSION with the tools.
Deno.serve((req: Request) =>
  req.method === "GET" && new URL(req.url).pathname.endsWith("/mcp/version")
    ? Response.json({ version: VERSION })
    : handle(req)
);
