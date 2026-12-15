import assert from "node:assert/strict";
import { mkdtemp, mkdir, readFile, symlink, writeFile } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import plugin, { check, documentText, lastReply, targets } from "./index.mjs";

const testRoot = join(tmpdir(), "opencode");
await mkdir(testRoot, { recursive: true });
const directory = await mkdtemp(join(testRoot, "simple-english-test-"));

function event(sessionID = "test") {
  return { sessionID, system: [], messages: [], options: {}, tools: {} };
}

async function hooks(cwd = directory) {
  const session = new Map(), tool = new Map();
  await plugin.setup({
    session: { hook: async (name, fn) => session.set(name, fn), get: async () => ({ location: { directory: cwd } }) },
    tool: { hook: async (name, fn) => tool.set(name, fn) },
  });
  return { session, tool };
}

test("all four request kinds receive rules, including calls after compression", async () => {
  const { session } = await hooks();
  assert.deepEqual([...session.keys()], ["context", "compaction", "generate", "title"]);
  for (const hook of session.values()) {
    const request = event();
    await hook(request);
    assert.match(request.system.at(-1).text, /THE DOCUMENT/);
    assert.match(request.system.at(-1).text, /THE REPLY/);
    assert.deepEqual(request.messages, []);
  }
  const next = event();
  await session.get("context")(next);
  assert.match(next.system[0].text, /THE REPLY/);
});

test("existing instructions are not duplicated", async () => {
  const { session } = await hooks();
  const rules = (await readFile(join(homedir(), ".config/opencode/simple-english.md"), "utf8")).trim();
  const request = event();
  request.system = [{ type: "text", text: rules }];
  await session.get("context")(request);
  assert.equal(request.system.filter((part) => part.text.includes("THE REPLY")).length, 1);
  assert.match(request.system.at(-1).text, /Review your writing/);
});

test("reply feedback ignores reasoning, tools, code, and clean replies", async () => {
  assert.equal(lastReply([{ role: "assistant", content: [{ type: "reasoning", text: "**hidden**" }, { type: "text", text: "Done." }] }, { role: "tool", content: [{ type: "text", text: "tool" }] }]), "Done.");
  assert.equal(await check({ reply: "Done.\n```md\n**bold** — ignored\n```" }), "");
  assert.equal(await check({ reply: "Three cases:\n- One.\n- Two.\n- Three." }), "");
  const note = await check({ reply: "Certainly, **yes** — simply use it. Let me know if it fails." });
  for (const expected of ["bold span", "em-dash", "filler opener", "filler closer", "filler word"]) assert.ok(note.includes(expected), note);
});

test("changed-line checks suppress obsolete 2.x rules and untouched violations", async () => {
  const before = "You should restart.\n\nThe process stops.\n";
  const note = await check({ documents: [{ path: "guide.md", before, text: "You should restart.\n\nYou would restart.\n" }] });
  assert.match(note, /line 3, banned_modal: would/);
  assert.doesNotMatch(note, /should/);
  const clean = "It might fail. It may fail. It could fail. It's uncertain. " + "word ".repeat(40);
  assert.equal(await check({ documents: [{ path: "guide.md", before: "", text: clean }] }), "");
});

test("document line numbers and wrapped sentence context remain correct", async () => {
  const before = "# Guide\n\n~~~sh\nshould; utilize\n~~~\n\nRestart the server\nnow.\n";
  const text = before.replace("now.", "if it fails.");
  const note = await check({ documents: [{ path: "guide.md", before, text }] });
  assert.match(note, /line 7, trailing_condition/);
  assert.doesNotMatch(note, /banned_modal|semicolon|slop_word/);
});

test("patch targets cover adds, updates, moves, and exclude deletes", () => {
  assert.deepEqual(targets("patch", { patchText: "*** Begin Patch\n*** Add File: new.md\n+Hello\n*** Update File: old.md\n*** Move to: moved.md\n*** Delete File: deleted.md\n*** End Patch" }, directory), [
    { before: join(directory, "new.md"), path: join(directory, "new.md") },
    { before: join(directory, "old.md"), path: join(directory, "moved.md") },
  ]);
  assert.deepEqual(targets("shell", { command: "x" }, directory), []);
});

test("internal files, symlinks into internal files, code, and large files are excluded", async () => {
  assert.equal(await documentText(join(directory, "source.js")), null);
  const internal = join(directory, ".opencode", "memory.md");
  await mkdir(join(directory, ".opencode"));
  await writeFile(internal, "You should restart.");
  assert.equal(await documentText(internal), null);
  const link = join(directory, "linked.md");
  await symlink(internal, link);
  assert.equal(await documentText(link), null);
  const large = join(directory, "large.md");
  await writeFile(large, "x".repeat(1_000_001));
  assert.equal(await documentText(large), null);
});

test("write and patch feedback reaches only the owning session once", async () => {
  const { session, tool } = await hooks();
  const path = join(directory, "written.md");
  const call = { sessionID: "writer", id: "call", tool: "patch", input: { patchText: "*** Begin Patch\n*** Add File: written.md\n+You should restart.\n*** End Patch" } };
  await tool.get("execute.before")(call);
  await writeFile(path, "You should restart.");
  await tool.get("execute.after")({ ...call, status: "completed", result: { content: "Success" } });
  const other = event("other");
  await session.get("context")(other);
  assert.doesNotMatch(other.system.at(-1).text, /banned_modal/);
  const writer = event("writer");
  await session.get("context")(writer);
  assert.match(writer.system.at(-1).text, /banned_modal: should/);
  const next = event("writer");
  await session.get("context")(next);
  assert.doesNotMatch(next.system.at(-1).text, /banned_modal/);
});

test("failed tools do not report nonexistent edits", async () => {
  const { session, tool } = await hooks();
  const call = { sessionID: "failed", id: "call", tool: "write", input: { filePath: join(directory, "never-written.md") } };
  await tool.get("execute.before")(call);
  await tool.get("execute.after")({ ...call, status: "error", error: { message: "Denied" } });
  const request = event("failed");
  await session.get("context")(request);
  assert.doesNotMatch(request.system.at(-1).text, /Writing check of Markdown/);
});

test("advisory snapshots cannot block a tool when the session lookup fails", async () => {
  let before;
  await plugin.setup({ session: { hook: async () => {}, get: async () => { throw new Error("Unavailable"); } }, tool: { hook: async (name, fn) => { if (name === "execute.before") before = fn; } } });
  await assert.doesNotReject(before({ tool: "write", sessionID: "failure", id: "call", input: { filePath: "guide.md" } }));
});
