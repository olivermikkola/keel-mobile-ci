#!/usr/bin/env python3
"""Check the app's translations (Resources/<language>.lproj/Localizable.strings).

The English text in the Swift code is the key. This script reads those texts
and reports texts on the translated screens that have no translation yet,
translations whose text is gone, and mistakes in the table. A missing one shows
in English, so it is a warning: work on a screen never waits for a translation.

  scripts/app-text.py            check; fails on mistakes in the table
  scripts/app-text.py --missing  print the texts that still need a translation
"""
import os
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

# Screens that are translated in full. Others show English until they join.
SCREENS = """ContentView LocalViews SidebarView CustomizeView AboutView BackupView LibraryView ProjectView
FileEditReviewView LocalResultView ChatFeel ChatMessageContent VoiceBar DictationDoubtsRow
WebSearchSettingsView TaskNotifications KeelIntents OpenKeelIntents
LiveVisualCardView ImageStudio VideoStudio CarouselStudio CreativeStudio ShortVideoDraftView ShortVideoCard EnhanceImageView DecideView RepositoryView PublishView MCPConnectorsView ComputerChatView ComputerApprovalView ComputerReviewView HardwareTrendingView RuntimeBenchmarkView SolidDesignView SolidPlacement RoomScanView QRScannerView WebPreviewView MachineSessionRowView TaskLiveStatus""".split()

# Where SwiftUI, or String(localized:), looks a literal up by itself.
LOOKED_UP = re.compile(
    r"(?:\b(?:Text|Button|Label|Toggle|Section|TextField|SecureField|Picker|LabeledContent|Menu|Link|NavigationLink|"
    r"ProgressView|DisclosureGroup|DatePicker|ContentUnavailableView|AppText\.local)\("
    r"|\.(?:navigationTitle|alert|confirmationDialog|accessibilityLabel|accessibilityHint)\("
    r"|\b(?:localized|prompt|shortTitle): |LocalizedStringResource = |IntentDescription\(|requestValueDialog: |needsValueError\()$")
# Whole numbers are looked up as %lld, everything else as %@.
WHOLE_NUMBER = re.compile(
    r"^(?:Int\(.*\)|.*\.count(?: - 1)?|seconds|count|rate|index \+ 1|applied|pending|ask\.(?:calls|more)|"
    r"file\.\w+LeftOut|file\.chats|line\.(?:old|new)Line \?\? 0|sched\.interval_minutes|estimatedTokens\(.*\)|"
    r"min\(draft\.count, .*\)|CustomInstructions\.maxCharacters|ChatProject\.maxFiles|computer\.activeTurnCount|(?:VideoScript|CarouselScript)\.maxPhotos|document\.words|"
    r"(?:step|number|i|done) \+ 1|total|completed|recipe\.steps|entry\.sampleCount|applyingAll\?\.count \?\? 0|pct|Self\.maxDocuments|"
    r"MCPConnector\.maxToolsPerConnector)$")


def literals(source):
    """Every string literal as (line, code before it with its literals emptied, key)."""
    index, line, code = 0, 1, ""
    while index < len(source):
        if source.startswith("//", index):
            end = source.find("\n", index)
            index = len(source) if end < 0 else end
        elif source.startswith('#"', index):
            end = source.find('"#', index + 2)
            index = len(source) if end < 0 else end + 2
            code += '""'
        elif source.startswith('"""', index):
            end = source.find('"""', index + 3)
            block = source[index:len(source) if end < 0 else end + 3]
            line += block.count("\n")
            index += len(block)
            code += '""'
        elif source[index] == '"':
            key, end, inner = read_literal(source, index)
            yield line, code[-600:], key
            for piece in inner:
                for _, before, nested in literals(piece):
                    yield line, before, nested
            index = end
            code += '""'
        else:
            line += source[index] == "\n"
            # Line breaks and indentation do not matter to what comes before.
            code += "" if source[index].isspace() and code.endswith((" ", "(")) else " " if source[index].isspace() else source[index]
            index += 1


def read_literal(source, index):
    index += 1
    key, inner = "", []
    while index < len(source) and source[index] not in '"\n':
        if source.startswith("\\(", index):
            depth, start = 1, index + 2
            index = start
            while depth and index < len(source):
                if source[index] == '"':
                    _, index, _ = read_literal(source, index)
                    continue
                depth += {"(": 1, ")": -1}.get(source[index], 0)
                index += 1
            value = source[start:index - 1]
            inner.append(value)
            key += "%lld" if WHOLE_NUMBER.match(value) else "%@"
        elif source.startswith("\\u{", index):
            end = source.index("}", index)
            key += chr(int(source[index + 3:end], 16))
            index = end + 1
        elif source[index] == "\\":
            key += {"n": "\n", "t": "\t"}.get(source[index + 1], source[index + 1])
            index += 2
        else:
            key += "%%" if source[index] == "%" else source[index]
            index += 1
    # With a value in it, the text is a format, where a plain % is written %%.
    return key.replace("%%", "%" if not inner else "%%"), index + 1, inner


def needs_words(key):
    return re.search(r"[A-Za-z]{2}", re.sub(r"%(?:lld|@)", "", key)) is not None


def looked_up(before):
    # `x ? "a" : "b"` inside a call is looked up like a plain literal.
    if re.search(r'systemImage: [^",()]*(?:"" : )?$', before):
        return False
    ternary = re.sub(r'\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\? (?:""\)? : )?$', "(", before)
    return bool(LOOKED_UP.search(before) or (ternary != before and LOOKED_UP.search(ternary)))


def unescape(text):
    return re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), text)


def read_strings(path):
    text = path.read_text(encoding="utf-8")
    pairs = re.findall(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$', text, re.M)
    rest = [line for line in text.splitlines() if line and not line.startswith(("/*", "//", '"'))]
    broken = len([line for line in text.splitlines() if line.startswith('"')]) - len(pairs)
    return [(unescape(key), unescape(value)) for key, value in pairs], rest, broken


def placeholders(text):
    """{position: kind}; an unnumbered placeholder takes the next position."""
    found, position = {}, 0
    for number, kind in re.findall(r"%(?:(\d+)\$)?(lld|@)", text):
        position += 0 if number else 1
        found[int(number) if number else position] = kind
    return found


def main():
    sources = sorted((ROOT / "Sources").glob("*.swift")) + sorted((ROOT / "Harness").glob("*.swift"))
    every, wanted = set(), {}
    for path in sources:
        for line, before, key in literals(path.read_text(encoding="utf-8")):
            every.add(key)
            if path.stem in SCREENS and looked_up(before) and needs_words(key):
                wanted.setdefault(key, f"{path.name}:{line}")
    problems, warnings = [], []
    for table in sorted((ROOT / "Resources").glob("*.lproj/Localizable.strings")):
        name = table.parent.stem
        pairs, rest, broken = read_strings(table)
        translated = {}
        if broken or rest:
            problems.append(f"{name}: {broken + len(rest)} line(s) are not a \"key\" = \"value\"; pair")
        for key, value in pairs:
            if key in translated:
                problems.append(f"{name}: listed twice: {key!r}")
            translated[key] = value
            if key not in every:
                warnings.append(f"{name}: no longer in the code: {key!r}")
            have, need = placeholders(value), placeholders(key)
            if any(need.get(position) != kind for position, kind in have.items()):
                problems.append(f"{name}: placeholders do not match: {key!r}")
        for key, where in wanted.items():
            if key not in translated:
                warnings.append(f"{name}: not translated ({where}): {key!r}")
    if "--missing" in sys.argv:
        print("\n".join(problems + warnings))
        return 0
    for warning in warnings:
        print(f"::warning title=App text::{warning}" if os.environ.get("GITHUB_ACTIONS") else f"warning: {warning}")
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    print(f"App text: {len(wanted)} texts on {len(SCREENS)} screens, {len(warnings)} to update.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
