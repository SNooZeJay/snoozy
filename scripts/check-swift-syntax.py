#!/usr/bin/env python3
"""Parse every Swift file and report syntax errors.

A Linux workspace has no xcodebuild, so a full compile has to happen in CI.
This catches the cheapest class of mistake, a broken file, before a push.

    pip install tree-sitter tree-sitter-swift
    python3 scripts/check-swift-syntax.py [paths...]
"""

import pathlib
import sys

try:
    from tree_sitter import Language, Parser
    import tree_sitter_swift
except ImportError:
    sys.exit("Install the parser first: pip install tree-sitter tree-sitter-swift")


def main(argv: list) -> int:
    roots = [pathlib.Path(p) for p in argv[1:]] or [pathlib.Path("ios-native")]
    parser = Parser(Language(tree_sitter_swift.language()))
    bad = 0

    for root in roots:
        files = sorted(root.rglob("*.swift")) if root.is_dir() else [root]
        for path in files:
            source = path.read_bytes()
            tree = parser.parse(source)
            issues = []
            stack = [tree.root_node]
            while stack:
                node = stack.pop()
                if node.type == "ERROR" or node.is_missing:
                    line = node.start_point[0] + 1
                    snippet = source[node.start_byte:node.end_byte][:60].decode("utf-8", "replace")
                    issues.append((line, node.type, snippet))
                stack.extend(node.children)
            if issues:
                bad += 1
                print(f"{path}: {len(issues)} issue(s)")
                for line, kind, snippet in issues[:5]:
                    print(f"  line {line}: {kind}: {snippet!r}")

    print(f"checked files with syntax issues: {bad}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
