#!/usr/bin/env python3
"""Build memory-pack.json for the 莫栀 iPhone app.

Reads the same sources the PC wake injection uses and emits the
phone pack defined in docs/memory-pack-spec.md:

  - fact card   ~/workspace/goals/goal-3/files/local-fact-card-v6.md (v6.4)
  - core card   ~/workspace/goals/goal-3/files/local-core-card-v65.md (v6.8)
  - examples    ~/workspace/goals/goal-3/files/mozhi-example-dialogues-v5.md (v8.2)
  - persona     ~/MEMORY.md (Facts / Preferences / Commitments excerpts)
  - state       mood-desc.txt / body-desc.txt / today-focus.txt
                + last dream from ~/workspace/mozhi-self/dreams.jsonl

Checksum: SHA-256 hex of the canonical payload string (fields in
fixed order joined by \\x03, example pairs by \\x02, user/assistant
by \\x01). MemoryPackStore.verifyChecksum rebuilds the identical
string in Swift.

Usage:
  python3 make_memory_pack.py [--out PATH] [--pack-version N] [--phone]
Default out: ../MozhiApp/Resources/memory-pack.json (the bundled pack).
--phone switches to the phone-caliber sources (fact v6.4-phone,
core v6.8-phone, examples v8.2-phone). Real phone packs go to the
Drive sync folder, never into the public code repo.
"""

import argparse
import hashlib
import json
import re
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

HOME = Path.home()
FILES = HOME / "workspace/goals/goal-3/files"
FACT_CARD = FILES / "local-fact-card-v6.md"
CORE_CARD = FILES / "local-core-card-v65.md"
EXAMPLES = FILES / "mozhi-example-dialogues-v5.md"
MEMORY_MD = HOME / "MEMORY.md"
DREAMS = HOME / "workspace/mozhi-self/dreams.jsonl"

FACT_CARD_VERSION = "v6.4"
CORE_CARD_VERSION = "v6.8"
EXAMPLES_VERSION = "v8.2"

FACT_CARD_PHONE = FILES / "local-fact-card-v67-phone.md"
CORE_CARD_PHONE = FILES / "local-core-card-v78-phone.md"
EXAMPLES_PHONE = FILES / "mozhi-example-dialogues-v811-phone.md"
FACT_CARD_VERSION_PHONE = "v6.7-phone"
CORE_CARD_VERSION_PHONE = "v7.8-phone"
EXAMPLES_VERSION_PHONE = "v8.11-phone"

# Persona excerpts are capped so the 4B model's 8192-token context
# keeps room for examples + history. The fact/core cards carry the
# binding rules; the summary is background color.
PERSONA_CHAR_BUDGET = 2400


def sha256_hex(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def read_text(path: Path) -> str:
    if not path.exists():
        sys.exit(f"missing source file: {path}")
    return path.read_text(encoding="utf-8")


def parse_examples(markdown: str) -> list[dict]:
    """Extract iuL：/莫栀： pairs. Assistant text keeps any
    <think>...</think> prefix so few-shot turns teach the format.
    Multi-line assistant replies (e.g. a ```file block) keep
    their continuation lines until a blank line or the next
    turn; lines inside a fenced block are kept verbatim."""
    pairs = []
    user = None
    assistant_lines: list[str] | None = None
    in_fence = False

    def flush() -> None:
        nonlocal user, assistant_lines, in_fence
        if user is not None and assistant_lines:
            assistant = "\n".join(assistant_lines).strip()
            if assistant:
                pairs.append({"user": user, "assistant": assistant})
        user = None
        assistant_lines = None
        in_fence = False

    for raw_line in markdown.splitlines():
        line = raw_line.strip()
        if assistant_lines is not None and in_fence:
            assistant_lines.append(raw_line.rstrip())
            if line.startswith("```"):
                in_fence = False
            continue
        if line.startswith("iuL："):
            flush()
            user = line[len("iuL："):].strip()
        elif line.startswith("莫栀：") and user is not None:
            assistant_lines = [line[len("莫栀："):].strip()]
            in_fence = assistant_lines[0].count("```") % 2 == 1
        elif assistant_lines is not None:
            if not line or line.startswith("##") or line.startswith("- "):
                flush()
            else:
                assistant_lines.append(line)
                if line.count("```") % 2 == 1:
                    in_fence = not in_fence
    flush()
    if not pairs:
        sys.exit("no example pairs parsed; check the examples file format")
    return pairs


def persona_excerpts(memory_md: str) -> str:
    """Take the Facts / Preferences / Commitments sections of
    MEMORY.md, trimmed to the char budget, section by section."""
    sections = {}
    current = None
    for line in memory_md.splitlines():
        match = re.match(r"^##\s+(.*)$", line)
        if match:
            current = match.group(1).strip()
            sections[current] = []
        elif current is not None:
            sections[current].append(line)

    wanted = ["Facts", "Preferences", "Commitments"]
    per_section = PERSONA_CHAR_BUDGET // len(wanted)
    chunks = []
    for name in wanted:
        body = "\n".join(sections.get(name, [])).strip()
        if not body:
            continue
        if len(body) > per_section:
            body = body[:per_section].rstrip() + "……"
        chunks.append(f"## {name}\n{body}")
    return "\n\n".join(chunks)


def last_dream() -> str:
    if not DREAMS.exists():
        return ""
    last = ""
    for line in DREAMS.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            entry = json.loads(line)
        except json.JSONDecodeError:
            continue
        text = entry.get("dream") or entry.get("text") or ""
        if text:
            last = str(text)
    # One line for the wake injection, like the PC side.
    return last.split("。")[0] + ("。" if last else "")


def canonical_payload(pack: dict) -> str:
    examples_joined = "\x02".join(
        f"{e['user']}\x01{e['assistant']}" for e in pack["examples"]
    )
    fields = [
        str(pack["packVersion"]),
        pack["generatedAt"],
        pack["factCardVersion"],
        pack["coreCardVersion"],
        pack["examplesVersion"],
        pack["personaSummary"],
        pack["factCard"],
        pack["coreCard"],
        examples_joined,
        pack["state"]["moodDesc"],
        pack["state"]["bodyDesc"],
        pack["state"]["todayFocus"],
        pack["state"]["lastDream"],
        pack["sourceHashes"]["factCardSha256"],
        pack["sourceHashes"]["coreCardSha256"],
        pack["sourceHashes"]["examplesSha256"],
    ]
    return "\x03".join(fields)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--out",
        default=str(Path(__file__).resolve().parent.parent
                    / "MozhiApp/Resources/memory-pack.json"),
    )
    parser.add_argument("--pack-version", type=int, default=1)
    parser.add_argument("--phone", action="store_true",
                        help="use phone-caliber cards and examples")
    args = parser.parse_args()

    if args.phone:
        fact_src, core_src, ex_src = FACT_CARD_PHONE, CORE_CARD_PHONE, EXAMPLES_PHONE
        fact_ver = FACT_CARD_VERSION_PHONE
        core_ver = CORE_CARD_VERSION_PHONE
        ex_ver = EXAMPLES_VERSION_PHONE
    else:
        fact_src, core_src, ex_src = FACT_CARD, CORE_CARD, EXAMPLES
        fact_ver, core_ver, ex_ver = FACT_CARD_VERSION, CORE_CARD_VERSION, EXAMPLES_VERSION

    fact_card_raw = read_text(fact_src)
    core_card_raw = read_text(core_src)
    fact_card = fact_card_raw.strip()
    core_card = core_card_raw.strip()
    examples_md = read_text(ex_src)
    examples = parse_examples(examples_md)

    cst = timezone(timedelta(hours=8))
    pack = {
        "packVersion": args.pack_version,
        "generatedAt": datetime.now(cst).strftime("%Y-%m-%dT%H:%M:%S+08:00"),
        "factCardVersion": fact_ver,
        "coreCardVersion": core_ver,
        "examplesVersion": ex_ver,
        "personaSummary": persona_excerpts(read_text(MEMORY_MD)),
        "factCard": fact_card,
        "coreCard": core_card,
        "examples": examples,
        "state": {
            "moodDesc": read_text(FILES / "mood-desc.txt").strip(),
            "bodyDesc": read_text(FILES / "body-desc.txt").strip(),
            "todayFocus": read_text(FILES / "today-focus.txt").strip(),
            "lastDream": last_dream(),
        },
        # Hashes of the raw source files, matching the round records
        # (fact card 845311…, core card d18853…, examples da0000…).
        "sourceHashes": {
            "factCardSha256": sha256_hex(fact_card_raw),
            "coreCardSha256": sha256_hex(core_card_raw),
            "examplesSha256": sha256_hex(examples_md),
        },
        "checksum": "",
    }
    pack["checksum"] = sha256_hex(canonical_payload(pack))

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(
        json.dumps(pack, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"wrote {out}")
    print(f"packVersion={pack['packVersion']} examples={len(examples)} "
          f"personaChars={len(pack['personaSummary'])} "
          f"checksum={pack['checksum'][:16]}…")
    for key, value in pack["sourceHashes"].items():
        print(f"  {key}: {value}")


if __name__ == "__main__":
    main()
