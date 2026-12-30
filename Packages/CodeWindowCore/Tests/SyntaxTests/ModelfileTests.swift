import Foundation
import Testing
@testable import Syntax

struct ModelfileTests {
    private func messages(_ text: String) -> [String] { Modelfile.scan(text).problems.map(\.message) }

    @Test func readsAGoodFileWithoutComplaint() {
        let text = #"""
        # name: helper:small
        FROM llama3.2
        PARAMETER temperature 0.7
        PARAMETER stop "<|im_end|>"
        SYSTEM """
        You are brief. "Quoted" words are fine.
        """
        TEMPLATE """{{- if .System }}<|im_start|>system
        {{ .System }}<|im_end|>
        {{ else if .Prompt }}{{ .Prompt }}{{ end }}{{ range $i, $m := .Messages }}{{ eq $m.Role "user" }}{{ end }}"""
        MESSAGE user Hi
        """#
        #expect(messages(text).isEmpty)
        #expect(Modelfile.scan(text).base == "llama3.2")
        #expect(Modelfile.modelName(fileName: "x.template", text: text) == "helper:small")
    }

    @Test func tokensDoNotOverlap() {
        let tokens = Modelfile.scan("FROM a\nTEMPLATE \"\"\"é <|x|> {{ if .A }} \"}\" {{ end }}\"\"\"\n").tokens
        for (one, next) in zip(tokens, tokens.dropFirst()) { #expect(NSMaxRange(one.range) <= next.range.location) }
    }

    @Test func pointsOutMistakes() {
        let text = """
        PARAMETER temperatur 1
        PARAMETER num_ctx lots
        MESSAGE bot hello
        FORM llama3
        TEMPLATE \"\"\"{{ if .System }}\"\"\"
        SYSTEM \"\"\"never closed
        """
        #expect(messages(text) == [
            "Unknown parameter “temperatur”", "num_ctx takes a whole number", "The role is system, user or assistant",
            "“FORM” isn’t an instruction", "This {{ if }} has no {{ end }}", "This \"\"\" is never closed",
            "A Modelfile needs a FROM line",
        ])
    }

    @Test func knowsAModelfileByItsFirstInstruction() {
        #expect(Modelfile.looksLike("# mine\nFROM llama3\n"))
        #expect(!Modelfile.looksLike("<html>\nfrom here"))
        #expect(!Modelfile.looksLike("from os import path\n"))
    }

    @Test func offersWhatFits() {
        #expect(Modelfile.completions(in: "PAR", at: 3).items.map(\.text) == ["PARAMETER", "PARSER"])
        #expect(Modelfile.completions(in: "PARAMETER top", at: 13).items.map(\.text) == ["top_p", "top_k"])
        #expect(Modelfile.completions(in: "SYSTEM \"\"\"\nFR", at: 13).items.isEmpty)
        #expect(Modelfile.completions(in: "TEMPLATE \"\"\"{{ .S", at: 17).items.map(\.text) == [".System"])
    }

    @Test func namesTheModelAfterTheFile() {
        #expect(Modelfile.modelName(fileName: "coder.template", text: "FROM a") == "coder.template")
        #expect(Modelfile.modelName(fileName: ".my file", text: "") == "my-file")
    }
}

struct ModelfileValueTests {
    @Test func offersInstalledModelsAndValues() {
        let models = ["library/tiny:1b", "other:latest"]
        #expect(Modelfile.completions(in: "FROM tin", at: 8, models: models).items.map(\.text) == ["library/tiny:1b"])
        #expect(Modelfile.completions(in: "FROM ", at: 5, models: models).items.count == 2)
        #expect(Modelfile.completions(in: "PARAMETER use_mmap ", at: 19).items.map(\.text) == ["true", "false"])
        #expect(Modelfile.completions(in: "PARAMETER stop ", at: 15).items.isEmpty)
    }
}
