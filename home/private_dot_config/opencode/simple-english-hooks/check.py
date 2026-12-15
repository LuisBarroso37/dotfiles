"""Advisory OpenCode checks using the Simple English 3.0.1 linter."""
import difflib
import json
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent / "vendor"))
import ste_lint


def check_reply(text):
    counts = ste_lint.reader_check(text)["counts"]
    problems = []
    for key, label in (("em_dash", "em-dash"), ("bold_spans", "bold span")):
        if counts[key]:
            problems.append(f"{counts[key]} {label}(s)")
    prose = re.sub(r"`[^`]*`", " ", ste_lint.strip_fenced_code(text))
    slop = ste_lint.lint(prose, "descriptive")["violations"]["slop_word"]
    if slop:
        problems.append(f"{slop} filler word(s)")
    if re.search(r"^\s*(certainly|great question|you're absolutely right|sure[,!]|absolutely[,!])", prose, re.I):
        problems.append("a filler opener")
    if re.search(r"(i hope this helps|let me know if|feel free to)", prose, re.I):
        problems.append("a filler closer")
    return "Previous reply: " + ", ".join(problems) + ". Avoid these in the next reply." if problems else ""


def check_document(document):
    old, new = document["before"], document["text"]
    changed = set()
    for tag, _, _, start, end in difflib.SequenceMatcher(None, old.splitlines(), new.splitlines(), autojunk=False).get_opcodes():
        if tag in ("insert", "replace"):
            changed.update(range(start + 1, end + 1))
    rows, sentence_lines = new.splitlines(), set(changed)
    for line in changed:
        start = line
        while start > 1:
            previous = rows[start - 2].rstrip()
            if not previous.strip() or re.match(r"^\s*(?:[-*+]\s|\d+[.)]\s|#|>|\|)", rows[start - 1]) or previous.endswith((".", "!", "?", ":")):
                break
            start -= 1
        sentence_lines.update(range(start, line + 1))
    hits = []
    for hit in ste_lint.lint_detail(new, "descriptive"):
        category = hit["category"]
        # The upstream 3.x hook drops obsolete length, contraction, and uncertain-modal checks.
        if category in ("sentence_over_limit", "contraction") or (category == "banned_modal" and hit["text"].lower() in ("may", "might", "could")):
            continue
        if hit["line"] in (sentence_lines if category == "trailing_condition" else changed):
            hits.append(f"line {hit['line']}, {category}: {hit['text']}")
    if not hits:
        return ""
    return document["path"] + ":\n" + "\n".join(hits[:12]) + (f"\n{len(hits) - 12} more hits." if len(hits) > 12 else "")


def check(payload):
    notes = [check_reply(payload.get("reply", ""))]
    notes.extend(check_document(document) for document in payload.get("documents", []))
    return "\n".join(note for note in notes if note)


if __name__ == "__main__":
    print(json.dumps(check(json.load(sys.stdin))))
