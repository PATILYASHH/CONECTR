// PLANR's tools: what AI apps can read there and suggest, with the checks and
// the words. PLANR looks at everything again itself, and decides whether it
// asks the user first; what is caught here doesn't wait on the phone for
// nothing.
// No I/O here, so planr_test.ts covers it without a server.
//
// The format: docs/superpowers/specs/2026-12-23-ai-mcp-design.md

import { z } from "npm:zod@4.6.7";
import {
  checkPlanrList,
  filterReminders,
  isDay,
  type Json,
  type PAlarm,
  type PlanrSnapshot,
  type PNote,
  type PPart,
  type PRoutine,
  shortDay,
  ToolError,
} from "./lib.ts";

export interface Suggestion {
  action: string;
  payload: { [key: string]: Json | undefined };
  /** One line for the phone. PLANR says it again in its own words. */
  summary: string;
}

// The tool's own schema has checked them before they get here.
// deno-lint-ignore no-explicit-any
type Args = any;

interface Tool {
  name: string;
  title: string;
  description: string;
  input: z.ZodObject;
}
export interface ReadTool extends Tool {
  read(s: PlanrSnapshot, a: Args): { [key: string]: Json | undefined };
}
export interface SuggestTool extends Tool {
  /** It can change or delete what is there, not only add to it. */
  changes: boolean;
  make(s: PlanrSnapshot, a: Args, now: number): Suggestion;
}

/** What [tool] asks PLANR to do, once it is sure that this PLANR can. */
export function suggest(
  tool: SuggestTool,
  s: PlanrSnapshot,
  a: Args,
  now: number,
): Suggestion {
  const made = tool.make(s, a, now);
  const old = tooOld(s, made);
  if (old) throw new ToolError(old);
  return { ...made, summary: fit(made.summary) };
}

/**
 * Whether PLANR asks the user before it does what [made] says. It always does
 * before something reaches beyond the phone.
 */
export function asksFirst(
  s: PlanrSnapshot,
  made: Pick<Suggestion, "action" | "payload">,
): boolean {
  const steps = (made.payload.steps ?? []) as unknown as PPart[];
  return !(s.without ?? []).includes(made.action) ||
    steps.some((x) => x.type === "on_computer");
}

// ── What this PLANR can do, and what it shares ─────────────────────────────

/** All that PLANR 0.9 knows. It doesn't say so, and drops the rest silently. */
const FIRST: Record<string, string[]> = {
  add_reminder: ["title", "notes", "dueAt", "date", "allDay", "listId"],
  update_reminder: ["id", "title", "notes", "dueAt"],
  complete_reminder: ["id"],
  add_note: ["title", "body"],
};
const UPDATE = "ask the user to update PLANR";

function tooOld(s: PlanrSnapshot, made: Suggestion): string | null {
  const known = FIRST[made.action];
  if (s.actions ? !s.actions.includes(made.action) : !known) {
    return `The PLANR on the user's phone is too old for this: ${UPDATE}.`;
  }
  if (s.actions) return null;
  const more = Object.keys(made.payload).filter((k) => !known.includes(k));
  return more.length
    ? `The PLANR on the user's phone is too old for: ${
      more.join(", ")
    }. Leave that out, or ${UPDATE}.`
    : null;
}

const TITLES = {
  reminders: "Reminders and notes",
  alarms: "Alarms and routines",
};

/** Throws, with how to share it, unless the user shares it. */
function shared(s: PlanrSnapshot, what: keyof typeof TITLES) {
  if (!s.actions) {
    if (what === "reminders") return;
    throw new ToolError(
      `The PLANR on the user's phone is too old to share alarms and routines: ${UPDATE}.`,
    );
  }
  if (!s.sees?.[what]) {
    throw new ToolError(
      `The user doesn't share this with AI apps. They can in PLANR: Settings → Connected apps → Share with AI through CONECTR → "${
        TITLES[what]
      }".`,
    );
  }
}

// ── Small helpers ──────────────────────────────────────────────────────────

const SUMMARY = 300;

function fit(text: string, most = SUMMARY): string {
  const letters = [...text.replace(/\s+/g, " ").trim()];
  return letters.length <= most
    ? letters.join("")
    : letters.slice(0, most - 1).join("") + "…";
}

/** The parts that are there, one after the other. */
const words = (...parts: (string | false | null | undefined)[]): string =>
  parts.filter(Boolean).join(", ");

const plain = (name: string) =>
  name.trim().replaceAll("’", "'").replace(/\s+/g, " ").toLowerCase();
const isCalled = (name: string, said: string) => plain(name) === plain(said);

function byId<T extends { id: number }>(
  all: T[] | undefined,
  id: number,
  what: string,
  from: string,
): T {
  const found = all?.find((x) => x.id === id);
  if (!found) {
    throw new ToolError(`No ${what} with id ${id}: call ${from} for the ids.`);
  }
  return found;
}

/** The fields that say what to change. `delete: false` says nothing. */
const given = (a: Args): string[] =>
  Object.keys(a).filter((k) =>
    k !== "id" && a[k] !== undefined &&
    !(a[k] === false && (k === "delete" || k === "noDate"))
  );

/** [field] says all there is to do, so nothing else can come with it. */
function alone(a: Args, field: string) {
  const others = given(a).filter((k) => k !== field);
  if (others.length) {
    throw new ToolError(
      `Suggest \`${field}\` on its own, without: ${others.join(", ")}.`,
    );
  }
}

const NOTHING = "Nothing to change.";

function named(value: string | undefined, what: string): string {
  const name = value?.trim();
  if (!name) throw new ToolError(`${what} needs a name.`);
  return name;
}

function checkDay(day: string) {
  if (!isDay(day)) throw new ToolError(`${day} is not a date: use YYYY-MM-DD.`);
}

const onOff = (on: boolean) => on ? "on" : "off";
const turned = (on: boolean) => `turned ${onOff(on)}`;

/** Without what isn't there. */
function only<T extends object>(o: T): { [key: string]: Json | undefined } {
  return Object.fromEntries(
    Object.entries(o).filter(([, v]) => v !== undefined),
  );
}

const WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];

/** "every day", "on weekdays", "on Mon, Fri". */
function onDays(days: number[]): string {
  const d = sorted(days).join("");
  if (d === "1234567") return "every day";
  if (d === "12345") return "on weekdays";
  if (d === "67") return "at weekends";
  return `on ${sorted(days).map((x) => WEEKDAYS[x - 1]).join(", ")}`;
}
const sorted = (days: number[]) => [...new Set(days)].sort((a, b) => a - b);

/** "7:00" as PLANR writes it. */
const clockOf = (time: string) => time.padStart(5, "0");

// ── Fields ─────────────────────────────────────────────────────────────────

const id = z.number().int();
const day = z.string().describe("YYYY-MM-DD");
const clock = z.string().regex(
  /^([01]?\d|2[0-3]):[0-5]\d$/,
  'must be a time like "07:00"',
).describe('24 hours, by the phone\'s clock: "07:00"');
const days = z.array(z.number().int().min(1).max(7)).min(1).max(7)
  .describe("1 = Monday … 7 = Sunday");
const percent = z.number().int().min(0).max(100);
const COLOURS = [
  "blue",
  "green",
  "orange",
  "red",
  "purple",
  "teal",
  "yellow",
  "grey",
] as const;

// ── Reminders ──────────────────────────────────────────────────────────────

const REPEATS = {
  none: "no repeat",
  daily: "every day",
  weekdays: "every weekday",
  weekly: "every week",
  monthly: "every month",
  yearly: "every year",
} as const;

const reminderFields = {
  notes: z.string().max(1000).optional().describe("Its details"),
  at: z.string().datetime({ offset: true }).optional().describe(
    "Date and time, e.g. 2026-12-24T09:30:00+05:30",
  ),
  date: day.optional().describe("YYYY-MM-DD, for one that lasts all day"),
  list: z.string().max(24).optional().describe(
    'A list\'s name; a new list is made if there is none. "" for no list',
  ),
  listId: id.optional().describe("Instead of `list`"),
  repeat: z.enum(
    Object.keys(REPEATS) as [
      keyof typeof REPEATS,
      ...(keyof typeof REPEATS)[],
    ],
  ).optional(),
  early: z.number().int().min(0).max(10080).optional().describe(
    "Also reminds this many minutes before, at most a week",
  ),
  rings: z.boolean().optional().describe(
    "Rings like an alarm instead of showing a notification",
  ),
  pinned: z.boolean().optional().describe("Stays at the top"),
};

/** When it is due, as PLANR takes it and in words. Null if nothing is said. */
function due(
  a: Args,
): { payload: { dueAt?: number; date?: string }; words: string } | null {
  if ([a.at, a.date, a.noDate || undefined].filter(Boolean).length > 1) {
    throw new ToolError("Give only one of `at`, `date` and `noDate`.");
  }
  if (a.at) {
    return {
      payload: { dueAt: Date.parse(a.at) },
      words: `${shortDay(a.at.slice(0, 10))} ${a.at.slice(11, 16)}`,
    };
  }
  if (a.date) {
    checkDay(a.date);
    return { payload: { date: a.date }, words: `${shortDay(a.date)}, all day` };
  }
  return null;
}

/** The list it goes on. One that isn't there yet is made on the way. */
function listFor(
  s: PlanrSnapshot,
  a: Args,
): { payload: { listId?: number | null; list?: string }; words?: string } {
  if (a.listId !== undefined) {
    const bad = checkPlanrList(s, a.listId);
    if (bad) throw new ToolError(bad);
    const name = s.lists?.find((l) => l.id === a.listId)?.name;
    return { payload: { listId: a.listId }, words: `in ${name}` };
  }
  if (a.list === undefined) return { payload: {} };
  const name = a.list.trim();
  if (!name) return { payload: { listId: null }, words: "no list" };
  const list = s.lists?.find((l) => isCalled(l.name, name));
  return list
    ? { payload: { listId: list.id }, words: `in ${list.name}` }
    : { payload: { list: name }, words: `in the new list ${name}` };
}

const NO_REPEAT = "Without a date it can't repeat.";

function newReminder(s: PlanrSnapshot, a: Args): Suggestion {
  const title = a.title.trim();
  if (!title) throw new ToolError("The reminder needs a title.");
  const when = due(a);
  if (!when) {
    throw new ToolError("Give `at` (date and time) or `date` (all day).");
  }
  const list = listFor(s, a);
  const repeats = a.repeat && a.repeat !== "none";
  return {
    action: "add_reminder",
    payload: only({
      title,
      notes: a.notes || undefined,
      ...when.payload,
      allDay: a.date !== undefined,
      ...(list.payload.listId !== null && list.payload),
      repeat: repeats ? a.repeat : undefined,
      early: a.early || undefined,
      rings: a.rings || undefined,
      pinned: a.pinned || undefined,
    }),
    summary: `New reminder: ${
      words(
        title,
        when.words,
        repeats && REPEATS[a.repeat as keyof typeof REPEATS],
        a.rings && "with alarm",
        list.payload.listId !== null && list.words,
      )
    }`,
  };
}

function changeReminder(s: PlanrSnapshot, a: Args): Suggestion {
  shared(s, "reminders");
  const r = byId(s.reminders, a.id, "reminder", "planr_reminders");
  if (a.delete) {
    alone(a, "delete");
    return {
      action: "delete_reminder",
      payload: { id: r.id },
      summary: `Delete the reminder: ${r.title}`,
    };
  }
  if (a.complete !== undefined) {
    alone(a, "complete");
    if (a.complete === r.completed) {
      throw new ToolError(
        r.completed ? "It is done already." : "It isn't done.",
      );
    }
    return a.complete
      ? {
        action: "complete_reminder",
        payload: { id: r.id },
        summary: `Tick off: ${r.title}`,
      }
      : {
        action: "reopen_reminder",
        payload: { id: r.id },
        summary: `Put back on the list: ${r.title}`,
      };
  }
  if (!given(a).length) throw new ToolError(NOTHING);
  if (r.xpenc) {
    throw new ToolError(
      "That reminder comes from XPENC, so it can only be changed there.",
    );
  }
  const title = a.title?.trim();
  if (a.title !== undefined && !title) {
    throw new ToolError("The reminder needs a title.");
  }
  const when = due(a);
  const repeats = a.repeat && a.repeat !== "none";
  if (repeats && (a.noDate || (!when && r.dueAt == null))) {
    throw new ToolError(NO_REPEAT);
  }
  const list = listFor(s, a);
  return {
    action: "update_reminder",
    payload: only({
      id: r.id,
      title,
      notes: a.notes,
      ...when?.payload,
      noDate: a.noDate || undefined,
      ...list.payload,
      repeat: a.repeat,
      early: a.early,
      rings: a.rings,
      pinned: a.pinned,
    }),
    summary: `Change "${r.title}": ${
      words(
        title && `new title "${title}"`,
        when?.words,
        a.noDate && "no date",
        a.repeat && REPEATS[a.repeat as keyof typeof REPEATS],
        a.rings !== undefined && (a.rings ? "with alarm" : "without alarm"),
        a.early !== undefined &&
          (a.early ? `also ${a.early} min before` : "no early reminder"),
        list.words,
        a.pinned !== undefined &&
          (a.pinned ? "pinned to the top" : "no longer pinned"),
        a.notes !== undefined &&
          (a.notes.trim() ? "new details" : "no details"),
      )
    }`,
  };
}

/** The one that is called [name] already. */
function taken(
  all: { id: number; name: string }[] | undefined,
  name: string,
  what: string,
  not?: number,
) {
  const same = all?.find((x) => x.id !== not && isCalled(x.name, name));
  if (same) {
    throw new ToolError(
      `There is already a ${what} called ${same.name}, with id ${same.id}.`,
    );
  }
}

const XPENC = "XPENC";

function changeList(s: PlanrSnapshot, a: Args): Suggestion {
  if (a.id === undefined) {
    if (a.delete) {
      throw new ToolError("Which list? Give its id from planr_reminders.");
    }
    const name = named(a.name, "The list");
    taken(s.lists, name, "list");
    return {
      action: "add_list",
      payload: only({ name, colour: a.colour }),
      summary: `New list: ${words(name, a.colour)}`,
    };
  }
  shared(s, "reminders");
  const l = byId(s.lists, a.id, "list", "planr_reminders");
  if (a.delete) {
    alone(a, "delete");
    return {
      action: "delete_list",
      payload: { id: l.id },
      summary: `Delete the list: ${l.name}. Its reminders stay`,
    };
  }
  if (!given(a).length) throw new ToolError(NOTHING);
  const name = a.name === undefined ? undefined : named(a.name, "The list");
  if (name) {
    if (l.name === XPENC && name !== XPENC) {
      throw new ToolError(
        "XPENC's dues come into that list, so it keeps its name.",
      );
    }
    taken(s.lists, name, "list", l.id);
  }
  return {
    action: "update_list",
    payload: only({ id: l.id, name, colour: a.colour }),
    summary: `Change the list ${l.name}: ${
      words(name && `new name ${name}`, a.colour)
    }`,
  };
}

// ── Alarms ─────────────────────────────────────────────────────────────────

const PATTERNS = [
  "basic",
  "heartbeat",
  "ticktock",
  "waltz",
  "zigzig",
] as const;

const alarmFields = {
  name: z.string().max(40).optional(),
  days: days.optional().describe(
    "Rings every week on these days, 1 = Monday … 7 = Sunday",
  ),
  date: day.optional().describe(
    "Rings once, on this day. Without `days` and `date`: the next time it is that late",
  ),
  group: z.string().max(30).optional().describe(
    'An alarm group\'s name; a new group is made if there is none. "" for no group',
  ),
  snooze: z.number().int().min(0).max(60).optional().describe(
    "Minutes; 0 = it can't be snoozed",
  ),
  snoozeTimes: z.number().int().min(0).max(10).optional().describe(
    "0 = as often as the user wants",
  ),
  volume: z.number().int().min(5).max(100).optional().describe("Percent"),
  sound: z.enum(["phone", "none"]).optional().describe(
    "The phone's alarm sound, or none",
  ),
  startQuietly: z.boolean().optional(),
  readAloud: z.boolean().optional().describe("Says the time and its name"),
  vibrate: z.boolean().optional(),
  pattern: z.enum(PATTERNS).optional().describe("How it vibrates"),
  stopBySums: z.boolean().optional().describe(
    "Only solving sums stops it",
  ),
  planAfter: z.boolean().optional().describe(
    "Shows today's plan once it is stopped",
  ),
};

/** "07:00 on weekdays", "30 Dec 09:15", "15:00, once". */
function rings(a: { time: string; days?: number[]; date?: string }): string {
  if (a.days?.length) return `${a.time} ${onDays(a.days)}`;
  return a.date ? `${shortDay(a.date)} ${a.time}` : `${a.time}, once`;
}
const alarmWords = (a: PAlarm) => words(a.name, rings(a));

/** The group it goes in. One that isn't there yet is made on the way. */
function groupFor(
  s: PlanrSnapshot,
  said: string | undefined,
): { payload: { groupId?: number | null; group?: string }; words?: string } {
  if (said === undefined) return { payload: {} };
  const name = said.trim();
  if (!name) return { payload: { groupId: null }, words: "no group" };
  const group = s.alarmGroups?.find((g) => isCalled(g.name, name));
  if (group) {
    return { payload: { groupId: group.id }, words: `in ${group.name}` };
  }
  return {
    payload: { group: name },
    words: s.alarmGroups ? `in the new group ${name}` : `in the group ${name}`,
  };
}

/** The time and days of a new or changed alarm. */
function ringsAt(a: Args, now: number) {
  if (a.days && a.date) {
    throw new ToolError(
      "An alarm rings on days of the week or on one date, not both.",
    );
  }
  if (a.date) {
    checkDay(a.date);
    // It is later nowhere than 12 hours behind UTC.
    if (a.date < new Date(now - 12 * 3600_000).toISOString().slice(0, 10)) {
      throw new ToolError(`${a.date} is over.`);
    }
  }
  return {
    time: a.time && clockOf(a.time),
    days: a.days && sorted(a.days),
    date: a.date,
  };
}

const alarmSettings = (a: Args) => ({
  snooze: a.snooze,
  snoozeTimes: a.snoozeTimes,
  volume: a.volume,
  sound: a.sound,
  startQuietly: a.startQuietly,
  readAloud: a.readAloud,
  vibrate: a.vibrate,
  pattern: a.pattern,
  stopBySums: a.stopBySums,
  planAfter: a.planAfter,
});

function newAlarm(s: PlanrSnapshot, a: Args, now: number): Suggestion {
  const at = ringsAt(a, now);
  const name = a.name?.trim() || undefined;
  const group = groupFor(s, a.group || undefined);
  return {
    action: "add_alarm",
    payload: only({
      name,
      ...at,
      ...group.payload,
      ...alarmSettings(a),
      on: a.on === false ? false : undefined,
    }),
    summary: `New alarm: ${
      words(name, rings(at), group.words, a.on === false && turned(false))
    }`,
  };
}

function changeAlarm(s: PlanrSnapshot, a: Args, now: number): Suggestion {
  shared(s, "alarms");
  const alarm = byId(s.alarms, a.id, "alarm", "planr_alarms");
  const id = alarm.id;
  if (a.change) {
    alone(a, "change");
    switch (a.change) {
      case "delete":
        return {
          action: "delete_alarm",
          payload: { id },
          summary: `Delete the alarm: ${alarmWords(alarm)}`,
        };
      case "skip_next":
        return skipNext(s, alarm);
      case "undo_skip":
        if (!alarm.skips) throw new ToolError("It isn't skipped.");
        return {
          action: "skip_alarm",
          payload: { id, skip: false },
          summary: `Let the alarm ring after all: ${
            words(alarm.name, atTime(alarm.skips))
          }`,
        };
      default:
        return {
          action: "set_alarm_enabled",
          payload: { id, on: switchedTo(a.change === "on", alarm.on) },
          summary: `Turn ${a.change} the alarm: ${alarmWords(alarm)}`,
        };
    }
  }
  if (!given(a).length) throw new ToolError(NOTHING);
  const at = ringsAt(a, now);
  const group = groupFor(s, a.group);
  return {
    action: "update_alarm",
    payload: only({
      id,
      name: a.name?.trim(),
      ...at,
      ...group.payload,
      ...alarmSettings(a),
    }),
    summary: `Change the alarm ${alarmWords(alarm)}: ${
      words(
        a.name !== undefined &&
          (a.name.trim() ? `new name ${a.name.trim()}` : "no name"),
        [at.date && shortDay(at.date), at.time, at.days && onDays(at.days)]
          .filter(Boolean).join(" "),
        group.words,
        a.snooze !== undefined &&
          `snooze: ${a.snooze ? `${a.snooze} min` : "off"}`,
        a.snoozeTimes !== undefined &&
          `snooze ${a.snoozeTimes ? `${a.snoozeTimes} times` : "without end"}`,
        a.volume !== undefined && `volume: ${a.volume}%`,
        a.sound && (a.sound === "none" ? "no sound" : "the phone's sound"),
        a.startQuietly !== undefined &&
          `start quietly: ${onOff(a.startQuietly)}`,
        a.readAloud !== undefined &&
          `say the time and name: ${onOff(a.readAloud)}`,
        a.vibrate !== undefined && `vibrate: ${onOff(a.vibrate)}`,
        a.pattern && `vibration pattern: ${a.pattern}`,
        a.stopBySums !== undefined && `stop by sums: ${onOff(a.stopBySums)}`,
        a.planAfter !== undefined &&
          `show today's plan after: ${onOff(a.planAfter)}`,
      )
    }`,
  };
}

/** "28 Dec 07:00" for "2026-12-28T07:00". */
const atTime = (at: string) =>
  `${shortDay(at.slice(0, 10))} ${at.slice(11, 16)}`;

function switchedTo(on: boolean, now: boolean): boolean {
  if (on === now) throw new ToolError(`It is ${onOff(on)} already.`);
  return on;
}

function groupThatIsOff(s: PlanrSnapshot, a: PAlarm): string | null {
  const group = s.alarmGroups?.find((g) => g.id === a.groupId && !g.on);
  return group ? `Its group ${group.name} is off` : null;
}

function skipNext(s: PlanrSnapshot, a: PAlarm): Suggestion {
  const why = !a.days?.length
    ? "It rings only once: turn it off instead"
    : a.skips
    ? "It is skipped already"
    : !a.on
    ? "It is off already"
    : groupThatIsOff(s, a);
  if (why) throw new ToolError(`${why}.`);
  return {
    action: "skip_alarm",
    // With its day, so that it can't skip the one after.
    payload: only({ id: a.id, skip: true, date: a.next?.slice(0, 10) }),
    summary: `Skip the alarm once: ${words(a.name, a.next && atTime(a.next))}`,
  };
}

function changeGroup(s: PlanrSnapshot, a: Args): Suggestion {
  if (a.id === undefined) {
    if (a.delete) {
      throw new ToolError("Which group? Give its id from planr_alarms.");
    }
    const name = named(a.name, "The group");
    taken(s.alarmGroups, name, "group");
    return {
      action: "add_alarm_group",
      payload: only({ name, on: a.on === false ? false : undefined }),
      summary: `New alarm group: ${
        words(name, a.on === false && turned(false))
      }`,
    };
  }
  shared(s, "alarms");
  const g = byId(s.alarmGroups, a.id, "alarm group", "planr_alarms");
  if (a.delete) {
    alone(a, "delete");
    return {
      action: "delete_alarm_group",
      payload: { id: g.id },
      summary: `Delete the alarm group: ${g.name}. Its alarms stay`,
    };
  }
  if (!given(a).length) throw new ToolError(NOTHING);
  if (a.name === undefined) {
    const n = alarmsIn(s, g.id);
    return {
      action: "set_alarm_group_enabled",
      payload: { id: g.id, on: switchedTo(a.on, g.on) },
      summary: `Turn ${onOff(a.on)} the alarm group: ${g.name}, ${n} alarm${
        n === 1 ? "" : "s"
      }`,
    };
  }
  const name = named(a.name, "The group");
  taken(s.alarmGroups, name, "group", g.id);
  return {
    action: "update_alarm_group",
    payload: only({ id: g.id, name, on: a.on }),
    summary: `Change the alarm group ${g.name}: ${
      words(`new name ${name}`, a.on !== undefined && turned(a.on))
    }`,
  };
}

const alarmsIn = (s: PlanrSnapshot, groupId: number) =>
  (s.alarms ?? []).filter((x) => x.groupId === groupId).length;

// ── Routines ───────────────────────────────────────────────────────────────

/** What each kind of condition or step can't do without, and what it takes. */
type Kinds = Record<string, { needs?: string[]; takes?: string[] }>;

const CONDITIONS: Kinds = {
  time: { takes: ["at", "from", "to", "days"] },
  days: { needs: ["days"] },
  alarm_stopped: { takes: ["alarmId"] },
  place: { needs: ["place"], takes: ["there", "metres"] },
  device: { needs: ["device"], takes: ["connected"] },
  wifi: { needs: ["network"], takes: ["connected"] },
  charger: { takes: ["plugged"] },
  nfc_tag: { takes: ["tag"] },
  by_hand: {},
};
const STEPS: Kinds = {
  wifi: { needs: ["on"] },
  join_wifi: { needs: ["network"], takes: ["leaveAtEnd"] },
  bluetooth: { needs: ["on"] },
  connect_device: { needs: ["device"] },
  do_not_disturb: { needs: ["on"] },
  sound: { needs: ["mode"] },
  media_volume: { needs: ["percent"] },
  brightness: { needs: ["percent"] },
  auto_rotate: { needs: ["on"] },
  alarm_group: { needs: ["on"], takes: ["group", "groupId"] },
  message: { needs: ["text"] },
  todays_plan: {},
  open_app: { needs: ["app"] },
  on_computer: { needs: ["command"], takes: ["value"] },
};

/** What ORBTR can do on a computer. Some of it needs to know what to open. */
const COMMANDS: Record<string, { says: string; opens?: string }> = {
  openUrl: { says: "open a link", opens: "link" },
  launchApp: { says: "open an app", opens: "app" },
  mediaPlayPause: { says: "play or pause" },
  mediaNext: { says: "next track" },
  toggleMute: { says: "mute or unmute" },
  lockPc: { says: "lock the screen" },
  sleepPc: { says: "put it to sleep" },
  screenshot: { says: "take a screenshot" },
};

const kindOf = (kinds: Record<string, unknown>) =>
  z.enum(Object.keys(kinds) as [string, ...string[]]);

/** More of them than anybody can follow. */
const MOST = 20;

const condition = z.strictObject({
  type: kindOf(CONDITIONS),
  at: clock.optional(),
  from: clock.optional(),
  to: clock.optional(),
  days: days.optional(),
  alarmId: id.optional(),
  place: z.string().max(100).optional(),
  there: z.boolean().optional(),
  metres: z.number().int().min(100).max(1000).optional().describe(
    "How near counts as there, 150 if not given",
  ),
  device: z.string().max(100).optional(),
  network: z.string().max(100).optional(),
  connected: z.boolean().optional(),
  plugged: z.boolean().optional(),
  tag: z.string().max(100).optional(),
});
const step = z.strictObject({
  type: kindOf(STEPS),
  on: z.boolean().optional(),
  network: z.string().max(100).optional(),
  leaveAtEnd: z.boolean().optional(),
  device: z.string().max(100).optional(),
  mode: z.enum(["on", "vibrate", "off"]).optional(),
  percent: percent.optional(),
  group: z.string().max(30).optional(),
  groupId: id.optional(),
  text: z.string().max(200).optional(),
  app: z.string().max(100).optional(),
  command: kindOf(COMMANDS).optional(),
  value: z.string().trim().max(500).optional(),
});

const routineFields = {
  match: z.enum(["all", "any"]).optional().describe(
    "all (if not given): runs while every condition is so. any: one is enough",
  ),
  conditions: z.array(condition).min(1).max(MOST).describe(
    "When it runs. time: `at` a moment, or `from` … `to`, maybe only on `days`. days: all day on `days`. alarm_stopped: once the alarm `alarmId`, or any, is stopped. place: near a `place` saved in ExoMaps; there: false = after leaving it. device: a paired Bluetooth `device` is connected; connected: false = it isn't. wifi: the same with a `network`. charger: plugged in; plugged: false = not. nfc_tag: the user taps the NFC tag `tag`, or any if not given (needs their app ORBTR). by_hand: only when the user taps it, without other conditions.",
  ),
  steps: z.array(step).min(1).max(MOST).describe(
    "What it does, in this order. wifi, bluetooth, do_not_disturb, auto_rotate: `on`. join_wifi: a `network`; it is left at the end unless leaveAtEnd is false, and the user types its password in PLANR. connect_device: a paired Bluetooth `device` that plays sound. sound: `mode`. media_volume, brightness: `percent`. alarm_group: turns the alarm group `group` `on` or off. message: shows `text`. todays_plan: shows today's plan. open_app: `app`, as it is called on the phone. on_computer: `command` on the user's computer, through their app ORBTR; openUrl needs a link as `value`, launchApp the name of an app there. PLANR always asks the user before it takes that one.",
  ),
  putBack: z.boolean().optional().describe(
    "Puts everything back as it was when the routine ends; true if not given",
  ),
};

/** PLANR's sign for a name that the user keeps to themselves. */
const isSign = (name: string) => /^#[0-9a-f]{8}$/.test(name);

/** Reads conditions and steps as the AI app wrote them. */
class RoutineReader {
  /** @param was the routine that is changed: what it uses is known. */
  constructor(private s: PlanrSnapshot, private was?: PRoutine) {}

  conditions(all: PPart[]): PPart[] {
    const read = all.map((c) =>
      this.condition(shaped(c, CONDITIONS, "condition"))
    );
    if (read.length > 1 && read.some((c) => c.type === "by_hand")) {
      throw new ToolError(
        '"by_hand" stands alone: the user runs it, so nothing else starts it.',
      );
    }
    return read;
  }

  steps(all: PPart[]): PPart[] {
    return all.map((x) => this.step(shaped(x, STEPS, "step")));
  }

  private condition(c: PPart): PPart {
    switch (c.type) {
      case "time": {
        const { at, from, to } = c as {
          at?: string;
          from?: string;
          to?: string;
        };
        if (
          (at === undefined) === (from === undefined) ||
          (from === undefined) !== (to === undefined)
        ) {
          throw new ToolError('A time needs "at", or "from" and "to".');
        }
        const time = only({
          ...c,
          at: at && clockOf(at),
          from: from && clockOf(from),
          to: to && clockOf(to),
          days: c.days && sorted(c.days as number[]),
        });
        if (from && time.from === time.to) {
          throw new ToolError("The time ends when it begins.");
        }
        return time as PPart;
      }
      case "days":
        return { ...c, days: sorted(c.days as number[]) };
      case "alarm_stopped":
        if (c.alarmId !== undefined && this.s.alarms) {
          byId(this.s.alarms, c.alarmId as number, "alarm", "planr_alarms");
        }
        return c;
      case "place":
        return { ...c, place: this.place(c.place as string) };
      case "device":
        return { ...c, device: this.device(c.device as string) };
      case "nfc_tag":
        return only({ ...c, tag: this.tag(c.tag as string) }) as PPart;
      default:
        return c;
    }
  }

  private step(x: PPart): PPart {
    if (x.type === "on_computer") return this.onComputer(x);
    if (x.type === "connect_device") {
      const device = this.device(x.device as string);
      const known = this.s.routineKit?.devices?.find((d) => d.name === device);
      if (known && !known.playsSound) {
        throw new ToolError(`Music can't go to ${device}.`);
      }
      return { ...x, device };
    }
    if (x.type === "alarm_group") {
      const groups = this.s.alarmGroups;
      if (x.groupId === undefined && x.group === undefined) {
        throw new ToolError(
          'In a step of type "alarm_group", "group" is missing: its name.',
        );
      }
      if (!groups) return x;
      if (x.groupId !== undefined) {
        byId(groups, x.groupId as number, "alarm group", "planr_alarms");
      } else if (!groups.some((g) => isCalled(g.name, x.group as string))) {
        throw new ToolError(
          `There is no alarm group called ${x.group}. Suggest it first with propose_planr_alarm_group.`,
        );
      }
    }
    return x;
  }

  private onComputer(x: PPart): PPart {
    const command = x.command as string;
    const value = x.value as string | undefined;
    const { opens } = COMMANDS[command];
    if (!opens && value !== undefined) {
      throw new ToolError(`"${command}" doesn't take "value".`);
    }
    if (opens && !value) {
      throw new ToolError(`"${command}" needs "value": the ${opens}.`);
    }
    if (
      command === "openUrl" && !isSign(value!) &&
      !/^https?:\/\/\S+$/.test(value!)
    ) {
      throw new ToolError("The link has to begin with https://.");
    }
    const kit = this.s.routineKit?.computer;
    const mine = this.was?.steps.some((m) => m.type === "on_computer");
    if (kit && !kit.ready && !mine) {
      throw new ToolError(notYet("do anything on a computer", kit.why));
    }
    return x;
  }

  /** Nothing stands for any tag. */
  private tag(said = "any"): string | undefined {
    const kit = this.s.routineKit?.tags;
    const mine = used(this.was, "tag");
    const any = isCalled("any", said);
    const found = [...mine, ...any ? [] : kit?.names ?? []]
      .find((name) => isCalled(name, said));
    if (!found && kit && !kit.ready) {
      throw new ToolError(notYet("use NFC tags", kit.why));
    }
    if (any) return undefined;
    if (found) return found;
    if (isSign(said) || !kit?.names) return said;
    throw new ToolError(
      `There is no NFC tag called ${said}. ${
        kit.names.length
          ? `The user's tags: ${kit.names.join(", ")}.`
          : "There is none yet."
      } Others need "Tell PLANR" turned on for them in ORBTR.`,
    );
  }

  private place(said: string): string {
    const kit = this.s.routineKit?.places;
    const mine = used(this.was, "place");
    const known = [...mine, ...kit?.names ?? []];
    const found = known.find((name) => isCalled(name, said));
    if (found) return found;
    if (kit && !kit.ready) throw new ToolError(notYet("use places", kit.why));
    if (isSign(said) || !kit?.names) return said;
    throw new ToolError(
      `There is no place called ${said} in ExoMaps. ${
        kit.names.length
          ? `The user's places: ${kit.names.join(", ")}.`
          : "The user has saved none."
      } A new one can be suggested with propose_exomaps_place.`,
    );
  }

  private device(said: string): string {
    const kit = this.s.routineKit;
    // While Bluetooth is off, PLANR still knows the ones that its routines use.
    const known = [
      ...used(this.was, "device"),
      ...(kit?.devices ?? []).map((d) => d.name),
      ...(this.s.routines ?? []).flatMap((r) => used(r, "device")),
    ];
    const found = known.find((name) => isCalled(name, said));
    if (found) return found;
    if (isSign(said) || !kit?.devices) return said;
    throw new ToolError(
      kit.devicesWhy
        ? `PLANR can't see the paired devices: ${
          kit.devicesWhy.replace(/\.$/, "")
        }.`
        : `There is no paired device called ${said}. ${
          kit.devices.length
            ? `The user's devices: ${
              kit.devices.map((d) => d.name).join(", ")
            }.`
            : "Nothing is paired."
        }`,
    );
  }
}

const notYet = (what: string, why?: string) =>
  `PLANR can't ${what} yet${why ? `: ${why.replace(/\.$/, "")}` : ""}.`;

/** The places, devices or tags that [r] uses, by their names or signs. */
const used = (
  r: PRoutine | undefined,
  field: "place" | "device" | "tag",
): string[] =>
  [...r?.conditions ?? [], ...r?.steps ?? []].map((x) => x[field])
    .filter((x) => typeof x === "string");

/** One with the fields that its type takes, no more and no less. */
function shaped(part: PPart, kinds: Kinds, what: string): PPart {
  const { needs = [], takes = [] } = kinds[part.type];
  const has = only(part) as PPart;
  for (const key of Object.keys(has)) {
    if (key !== "type" && !needs.includes(key) && !takes.includes(key)) {
      throw new ToolError(
        `A ${what} of type "${part.type}" doesn't take "${key}".`,
      );
    }
  }
  for (const key of needs) {
    if (has[key] === undefined || String(has[key]).trim() === "") {
      throw new ToolError(
        `In a ${what} of type "${part.type}", "${key}" is missing.`,
      );
    }
  }
  return has;
}

/** It happens and is over at once. */
const isMoment = (c: PPart) =>
  c.type === "alarm_stopped" || c.type === "nfc_tag" ||
  (c.type === "time" && c.at !== undefined);

function clash(match: string, conditions: PPart[]) {
  if (match === "all" && conditions.filter(isMoment).length > 1) {
    throw new ToolError(
      'Two moments can\'t happen together. Use match "any", or give the time an end with "from" and "to".',
    );
  }
}

/** "when you leave Home, or at weekends". */
function whenWords(s: PlanrSnapshot, match: string, all: PPart[]): string {
  const happens = all.filter((c) => c.type !== "days" && c.from === undefined);
  const lasts = all.filter((c) => !happens.includes(c));
  const said = [
    ...happens.map((c, i) => (i ? "" : "when ") + happensWords(s, c)),
    ...lasts.map((c) => {
      const on = c.days ? onDays(c.days as number[]) : "";
      return c.type === "days"
        ? on
        : `from ${c.from} to ${c.to}${on && ` ${on}`}`;
    }),
  ];
  return said.join(match === "any" ? ", or " : " and ");
}

const nameOr = (name: Json | undefined, what: string) =>
  isSign(name as string) ? what : name as string;

function happensWords(s: PlanrSnapshot, c: PPart): string {
  const connects = c.connected === false ? "disconnects" : "connects";
  switch (c.type) {
    case "time":
      return `it is ${c.at}${c.days ? ` ${onDays(c.days as number[])}` : ""}`;
    case "alarm_stopped": {
      if (c.alarmId === undefined) return "you stop any alarm";
      const alarm = s.alarms?.find((x) => x.id === c.alarmId);
      return `you stop ${
        alarm ? `the alarm ${alarm.name || rings(alarm)}` : "an alarm"
      }`;
    }
    case "place":
      return `you ${c.there === false ? "leave" : "arrive at"} ${
        nameOr(c.place, "a place")
      }`;
    case "device":
      return `${nameOr(c.device, "a device")} ${connects}`;
    case "wifi":
      return `${
        isSign(c.network as string) ? "a network" : `${c.network} Wi-Fi`
      } ${connects}`;
    case "charger":
      return `you ${c.plugged === false ? "unplug" : "plug in"} the charger`;
    case "nfc_tag":
      return c.tag === undefined || isCalled("any", c.tag as string)
        ? "you tap any NFC tag"
        : `you tap ${
          isSign(c.tag as string) ? "an NFC tag" : `the NFC tag ${c.tag}`
        }`;
    default:
      return "you run it";
  }
}

const SOUNDS: Record<string, string> = {
  on: "sound on",
  vibrate: "vibrate",
  off: "sound off",
};

function thenWords(s: PlanrSnapshot, all: PPart[]): string {
  return all.map((x, i) => {
    // Settings are listed. What the user sees happen comes after them.
    const shows = ["message", "todays_plan", "open_app", "on_computer"]
      .includes(x.type);
    return (i ? (shows ? ", then " : ", ") : "") + stepWords(s, x);
  }).join("");
}

function stepWords(s: PlanrSnapshot, x: PPart): string {
  switch (x.type) {
    case "wifi":
      return `Wi-Fi ${onOff(x.on as boolean)}`;
    case "join_wifi":
      return `join ${nameOr(x.network, "a Wi-Fi network")}`;
    case "bluetooth":
      return `Bluetooth ${onOff(x.on as boolean)}`;
    case "connect_device":
      return `connect ${nameOr(x.device, "a device")}`;
    case "do_not_disturb":
      return `Do Not Disturb ${onOff(x.on as boolean)}`;
    case "sound":
      return SOUNDS[x.mode as string];
    case "media_volume":
      return `media volume ${x.percent}%`;
    case "brightness":
      return `brightness ${x.percent}%`;
    case "auto_rotate":
      return `auto-rotate ${onOff(x.on as boolean)}`;
    case "alarm_group": {
      const group = s.alarmGroups?.find((g) =>
        x.groupId === undefined
          ? isCalled(g.name, x.group as string)
          : g.id === x.groupId
      );
      return `all ${group?.name ?? x.group ?? ""} alarms ${
        onOff(x.on as boolean)
      }`;
    }
    case "message":
      return `show the message "${x.text}"`;
    case "open_app":
      return `open ${x.app}`;
    case "on_computer": {
      const { says, opens } = COMMANDS[x.command as string];
      const known = opens && !isSign(x.value as string);
      return `on the computer, ${
        known ? `open ${opens === "link" ? "the link " : ""}${x.value}` : says
      }`;
    }
    default:
      return "show today's plan";
  }
}

const capitalised = (text: string) => text[0].toUpperCase() + text.slice(1);

function newRoutine(s: PlanrSnapshot, a: Args): Suggestion {
  const name = named(a.name, "The routine");
  const reader = new RoutineReader(s);
  const conditions = reader.conditions(a.conditions);
  const steps = reader.steps(a.steps);
  const match = a.match ?? "all";
  clash(match, conditions);
  return {
    action: "add_routine",
    payload: only({
      name,
      match: a.match,
      conditions,
      steps,
      putBack: a.putBack,
      on: a.on === false ? false : undefined,
    }),
    summary: `New routine: ${name}. ${
      capitalised(whenWords(s, match, conditions))
    }: ${thenWords(s, steps)}${a.on === false ? ". Turned off" : ""}`,
  };
}

function changeRoutine(s: PlanrSnapshot, a: Args): Suggestion {
  shared(s, "alarms");
  const r = byId(s.routines, a.id, "routine", "planr_routines");
  const id = r.id;
  if (a.change) {
    alone(a, "change");
    switch (a.change) {
      case "delete":
        return {
          action: "delete_routine",
          payload: { id },
          summary: `Delete the routine: ${r.name}`,
        };
      case "run":
        if (r.running) throw new ToolError("It is running already.");
        return {
          action: "run_routine",
          payload: { id },
          summary: `Run the routine now: ${r.name}`,
        };
      case "stop":
        if (!r.running) throw new ToolError("It isn't running.");
        return {
          action: "stop_routine",
          payload: { id },
          summary: `Stop the routine: ${r.name}`,
        };
      default:
        if (r.on === undefined) {
          throw new ToolError("The user runs it by hand, so it has no switch.");
        }
        return {
          action: "set_routine_enabled",
          payload: { id, on: switchedTo(a.change === "on", r.on) },
          summary: `Turn ${a.change} the routine: ${r.name}`,
        };
    }
  }
  if (!given(a).length) throw new ToolError(NOTHING);
  const name = a.name === undefined ? undefined : named(a.name, "The routine");
  const reader = new RoutineReader(s, r);
  const conditions = a.conditions && reader.conditions(a.conditions);
  const steps = a.steps && reader.steps(a.steps);
  const match = a.match ?? r.match;
  if (conditions || a.match) clash(match, conditions ?? r.conditions);
  return {
    action: "update_routine",
    payload: only({
      id,
      name,
      match: a.match,
      conditions,
      steps,
      putBack: a.putBack,
    }),
    summary: `Change the routine ${r.name}: ${
      words(
        name && `new name ${name}`,
        (conditions || a.match) &&
          whenWords(s, match, conditions ?? r.conditions),
        steps && thenWords(s, steps),
        a.putBack !== undefined &&
          `put everything back at the end: ${onOff(a.putBack)}`,
      )
    }`,
  };
}

// ── Notes and the look ─────────────────────────────────────────────────────

const items = z.array(z.strictObject({
  text: z.string().min(1).max(500),
  done: z.boolean().optional(),
})).min(1).max(200).describe("For a checklist, instead of `body`");

const noteName = (n: PNote) =>
  n.title.trim() || n.body.trim().split("\n")[0] || "without a title";

const count = (all: unknown[]) =>
  `${all.length} item${all.length === 1 ? "" : "s"}`;

function newNote(_: PlanrSnapshot, a: Args): Suggestion {
  const title = a.title.trim();
  if (!title) throw new ToolError("The note needs a title.");
  notBoth(a);
  if (a.body === undefined && !a.items) {
    throw new ToolError("Give `body` (text) or `items` (a checklist).");
  }
  return {
    action: "add_note",
    payload: only({ title, body: a.body, items: a.items }),
    summary: `New note: ${words(title, a.items && count(a.items))}`,
  };
}

function notBoth(a: Args) {
  if (a.body !== undefined && a.items) {
    throw new ToolError("A note has text or a checklist, not both.");
  }
}

function changeNote(s: PlanrSnapshot, a: Args): Suggestion {
  shared(s, "reminders");
  const n = byId(s.notes, a.id, "note", "planr_notes");
  const id = n.id;
  if (a.change) {
    alone(a, "change");
    if (a.change === "delete") {
      return {
        action: "delete_note",
        payload: { id },
        summary: `Delete the note: ${noteName(n)}`,
      };
    }
    if (a.change === "archive") {
      return {
        action: "archive_note",
        payload: { id, on: true },
        summary: `Archive the note: ${noteName(n)}`,
      };
    }
    const on = a.change === "pin";
    if (on === (n.pinned ?? false)) {
      throw new ToolError(on ? "It is pinned already." : "It isn't pinned.");
    }
    return {
      action: "pin_note",
      payload: { id, on },
      summary: `${on ? "Pin" : "Unpin"} the note: ${noteName(n)}`,
    };
  }
  if (a.add !== undefined) {
    alone(a, "add");
    if (!a.add.trim()) throw new ToolError("There is nothing to add.");
    return {
      action: "append_note",
      payload: { id, text: a.add },
      summary: `Add to the note ${noteName(n)}: ${a.add}`,
    };
  }
  notBoth(a);
  const rewrites = a.body !== undefined || a.items !== undefined;
  if (!rewrites && a.title === undefined) throw new ToolError(NOTHING);
  if (rewrites) {
    if (n.cut) {
      throw new ToolError(
        "You see only the beginning of this note, so you can only add to it with `add`.",
      );
    }
    if (a.updatedAt === undefined) {
      throw new ToolError(
        "Give `updatedAt` as planr_notes gave it with the note, so that nothing the user wrote since is lost.",
      );
    }
    if (a.updatedAt !== n.updatedAt) {
      throw new ToolError(
        "The note was changed since you read it: call planr_notes again.",
      );
    }
  }
  return {
    action: "update_note",
    payload: only({
      id,
      title: a.title?.trim(),
      body: a.body,
      items: a.items,
      updatedAt: rewrites ? a.updatedAt : undefined,
    }),
    summary: `Change the note ${noteName(n)}: ${
      words(
        a.title !== undefined &&
          (a.title.trim() ? `new title ${a.title.trim()}` : "no title"),
        a.body !== undefined && "new text",
        a.items && `now ${count(a.items)}`,
      )
    }`,
  };
}

function setLook(s: PlanrSnapshot, a: Args): Suggestion {
  if (!a.theme && !a.mode) throw new ToolError("Give `theme` or `mode`.");
  const theme = a.theme ?? s.look?.theme;
  const mode = a.mode ?? s.look?.mode;
  if (theme === s.look?.theme && mode === s.look?.mode) {
    throw new ToolError("It looks like that already.");
  }
  return {
    action: "set_look",
    payload: only({ theme: a.theme, mode: a.mode }),
    summary: `Change PLANR's look: ${
      words(theme && capitalised(theme), theme !== "glass" && a.mode)
    }`,
  };
}

// ── The tools ──────────────────────────────────────────────────────────────

const ASKS =
  "Whether PLANR asks the user first or does it by itself is their choice: the answer says so. Deleting always asks.";

export const PLANR_READS: ReadTool[] = [
  {
    name: "planr_reminders",
    title: "Find PLANR reminders",
    description:
      'Reminders, soonest first, and the lists they are on. `due` is by the phone\'s clock, or a day alone if it lasts all day; `dueAt` is epoch ms. Those on the list "XPENC" are dues and can only be changed in XPENC.',
    input: z.object({
      status: z.enum(["open", "done", "all"]).default("open"),
      from: day.optional(),
      to: day.optional(),
      search: z.string().max(80).optional(),
      listId: id.optional(),
      limit: z.number().int().min(1).max(300).default(50),
    }),
    read(s, a) {
      shared(s, "reminders");
      const lists = new Map((s.lists ?? []).map((l) => [l.id, l.name]));
      const found = filterReminders(s, a);
      return {
        matched: found.length,
        lists: s.lists ?? [],
        reminders: found.slice(0, a.limit).map((r) =>
          only({
            id: r.id,
            title: r.title,
            notes: r.notes || undefined,
            ...(r.dueAt != null && {
              due: r.due ?? new Date(r.dueAt).toISOString(),
              dueAt: r.dueAt,
              allDay: r.allDay ?? false,
            }),
            list: r.listId == null
              ? undefined
              : lists.get(r.listId) ?? r.listId,
            repeat: r.repeat && r.repeat !== "none" ? r.repeat : undefined,
            early: r.early,
            rings: r.rings,
            pinned: r.pinned,
            from: r.xpenc ? XPENC : undefined,
            completed: r.completed,
          })
        ),
      };
    },
  },
  {
    name: "planr_alarms",
    title: "List PLANR alarms",
    description:
      "The user's alarms with all settings, when each rings next by the phone's clock, and the alarm groups that turn several on or off together. (Alarms that ring at a place are in exomaps_alarms.)",
    input: z.object({ status: z.enum(["on", "off", "all"]).default("all") }),
    read(s, a) {
      shared(s, "alarms");
      const groups = new Map((s.alarmGroups ?? []).map((g) => [g.id, g.name]));
      return {
        alarms: (s.alarms ?? [])
          .filter((x) => a.status === "all" || (a.status === "on") === x.on)
          .map((x) =>
            only({
              ...x,
              rings: rings(x),
              group: x.groupId === undefined
                ? undefined
                : groups.get(x.groupId),
              quiet: x.on ? groupThatIsOff(s, x) ?? undefined : undefined,
            })
          ),
        groups: (s.alarmGroups ?? []).map((g) => ({
          ...g,
          alarms: alarmsIn(s, g.id),
        })),
      };
    },
  },
  {
    name: "planr_routines",
    title: "List PLANR routines",
    description:
      "The user's routines: when they run and what they do, in words (`when`, `then`) and as the conditions and steps that propose_planr_routine_change takes back; `needs` is what one still misses on the phone. `thisPhone` says what a routine can use: the saved places, paired devices, networks and NFC tags if the user shares their names (a hidden one is a sign like #1a2b3c4d, which can be sent back), and what needs one tap from the user (`oneTap`). Read it before suggesting a routine.",
    input: z.object({}),
    read(s) {
      shared(s, "alarms");
      return {
        routines: (s.routines ?? []) as unknown as Json,
        thisPhone: (s.routineKit ?? {}) as Json,
      };
    },
  },
  {
    name: "planr_notes",
    title: "Find PLANR notes",
    description:
      "Notes, newest first, optionally matching a search. A checklist has `items` instead of `body`. `cut` means that only the beginning is here.",
    input: z.object({
      search: z.string().max(80).optional(),
      limit: z.number().int().min(1).max(100).default(20),
    }),
    read(s, a) {
      shared(s, "reminders");
      const q = a.search?.toLowerCase();
      const notes = (s.notes ?? [])
        .filter((n) => !q || `${n.title} ${n.body}`.toLowerCase().includes(q))
        .sort((x, y) => y.updatedAt - x.updatedAt);
      return {
        matched: notes.length,
        notes: notes.slice(0, a.limit).map((n) =>
          only({ ...n, body: n.items ? undefined : n.body })
        ),
      };
    },
  },
];

export const PLANR_SUGGESTS: SuggestTool[] = [
  {
    name: "propose_planr_reminder",
    title: "Suggest a PLANR reminder",
    description:
      `Suggests a new reminder. Give \`at\` (date and time with offset) or \`date\` for an all-day one. ${ASKS}`,
    input: z.object({ title: z.string().min(1).max(120), ...reminderFields }),
    changes: false,
    make: newReminder,
  },
  {
    name: "propose_planr_update",
    title: "Suggest a change to a PLANR reminder",
    description:
      `Suggests to tick off, put back, change, move or delete a reminder (ids from planr_reminders). Only what you give changes. ${ASKS}`,
    input: z.object({
      id,
      complete: z.boolean().optional().describe(
        "true ticks it off, false puts it back on the list. On its own",
      ),
      delete: z.boolean().optional().describe("On its own"),
      title: z.string().min(1).max(120).optional(),
      ...reminderFields,
      noDate: z.boolean().optional().describe("Takes its date away"),
    }),
    changes: true,
    make: changeReminder,
  },
  {
    name: "propose_planr_list",
    title: "Suggest a PLANR reminder list",
    description:
      `Suggests a new list for reminders, or with \`id\` (from planr_reminders) another name or colour for one, or to delete it; its reminders stay. ${ASKS}`,
    input: z.object({
      id: id.optional(),
      name: z.string().max(24).optional(),
      colour: z.enum(COLOURS).optional(),
      delete: z.boolean().optional().describe("On its own"),
    }),
    changes: true,
    make: changeList,
  },
  {
    name: "propose_planr_alarm",
    title: "Suggest a PLANR alarm",
    description:
      `Suggests a new alarm that rings at a time, on days of the week or once. What you leave out stays as PLANR sets it. For something to do at a time, prefer a reminder. ${ASKS}`,
    input: z.object({
      time: clock,
      ...alarmFields,
      on: z.boolean().optional().describe("false: it stays off for now"),
    }),
    changes: false,
    make: newAlarm,
  },
  {
    name: "propose_planr_alarm_change",
    title: "Suggest a change to a PLANR alarm",
    description:
      `Suggests to turn an alarm on or off, to skip its next ring only, to delete it, or to change its time and settings (ids from planr_alarms). Only what you give changes. ${ASKS}`,
    input: z.object({
      id,
      change: z.enum(["on", "off", "skip_next", "undo_skip", "delete"])
        .optional().describe("On its own, without other fields"),
      time: clock.optional(),
      ...alarmFields,
    }),
    changes: true,
    make: changeAlarm,
  },
  {
    name: "propose_planr_alarm_group",
    title: "Suggest a PLANR alarm group",
    description:
      `Suggests a new alarm group, or with \`id\` (from planr_alarms) to rename one, to turn all its alarms on or off together, or to delete it; its alarms stay. ${ASKS}`,
    input: z.object({
      id: id.optional(),
      name: z.string().max(30).optional(),
      on: z.boolean().optional(),
      delete: z.boolean().optional().describe("On its own"),
    }),
    changes: true,
    make: changeGroup,
  },
  {
    name: "propose_planr_routine",
    title: "Suggest a PLANR routine",
    description:
      `Suggests a routine: while its conditions are so, the phone does its steps, and puts things back when it ends. Call planr_routines first for the places, devices, networks and NFC tags it can use. Example: conditions [{"type":"place","place":"Home","there":false},{"type":"days","days":[1,2,3,4,5]}], steps [{"type":"wifi","on":false},{"type":"todays_plan"}]. ${ASKS}`,
    input: z.object({
      name: z.string().min(1).max(40),
      ...routineFields,
      on: z.boolean().optional().describe("false: it stays off for now"),
    }),
    changes: false,
    make: newRoutine,
  },
  {
    name: "propose_planr_routine_change",
    title: "Suggest a change to a PLANR routine",
    description:
      `Suggests to turn a routine on or off, to run it now, to stop it, to delete it, or to change it (ids from planr_routines). Only what you give changes, but \`conditions\` and \`steps\` replace all there are: take them from planr_routines, change what is needed and send them back. ${ASKS}`,
    input: z.object({
      id,
      change: z.enum(["on", "off", "run", "stop", "delete"]).optional()
        .describe("On its own, without other fields"),
      name: z.string().max(40).optional(),
      ...routineFields,
      conditions: routineFields.conditions.optional(),
      steps: routineFields.steps.optional(),
    }),
    changes: true,
    make: changeRoutine,
  },
  {
    name: "propose_planr_note",
    title: "Suggest a PLANR note",
    description:
      `Suggests a new note: a plan or a summary as \`body\`, or a checklist as \`items\`. ${ASKS}`,
    input: z.object({
      title: z.string().min(1).max(120),
      body: z.string().min(1).max(8000).optional(),
      items: items.optional(),
    }),
    changes: false,
    make: newNote,
  },
  {
    name: "propose_planr_note_change",
    title: "Suggest a change to a PLANR note",
    description:
      `Suggests to add to a note, to rewrite it, to pin, archive or delete it (ids from planr_notes). ${ASKS}`,
    input: z.object({
      id,
      add: z.string().max(8000).optional().describe(
        "Text to add at its end; in a checklist each line becomes an item. On its own",
      ),
      title: z.string().max(120).optional(),
      body: z.string().max(8000).optional().describe("Replaces its text"),
      items: items.optional(),
      updatedAt: z.number().int().optional().describe(
        "Needed with `body` or `items`: the note's updatedAt as you read it",
      ),
      change: z.enum(["pin", "unpin", "archive", "delete"]).optional()
        .describe("On its own, without other fields"),
    }),
    changes: true,
    make: changeNote,
  },
  {
    name: "propose_planr_look",
    title: "Suggest a look for PLANR",
    description:
      "Suggests another theme for the PLANR app (glass is always dark) or light or dark mode (auto: like the phone). PLANR always asks the user first.",
    input: z.object({
      theme: z.enum(["classic", "noir", "glass"]).optional(),
      mode: z.enum(["auto", "light", "dark"]).optional(),
    }),
    changes: true,
    make: setLook,
  },
];
