import Testing
import Syntax

struct SourceLanguageTests {
    @Test(arguments: [
        ("App.tsx", SourceLanguage.tsx), ("index.HTML", .html), ("run.sh", .shell), (".zshrc", .shell),
        ("a.mjs", .javascript), ("README.md", .markdown),
    ])
    func byName(name: String, expected: SourceLanguage) {
        #expect(SourceLanguage(fileName: name) == expected)
    }

    @Test(arguments: [
        ("#!/bin/zsh", SourceLanguage.shell), ("#!/usr/bin/env python3", .python),
        ("#!/usr/bin/env -S node --flag", .javascript),
    ])
    func byFirstLine(line: String, expected: SourceLanguage) {
        #expect(SourceLanguage(fileName: "run", firstLine: line) == expected)
    }

    @Test func otherFilesArePlain() {
        #expect(SourceLanguage(fileName: "notes.txt") == nil)
        #expect(SourceLanguage(fileName: "Makefile", firstLine: "all:") == nil)
    }
}
