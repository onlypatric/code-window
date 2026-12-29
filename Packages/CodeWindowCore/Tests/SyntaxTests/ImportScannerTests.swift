import Testing
@testable import Syntax

struct ImportScannerTests {
    @Test func findsEveryKindOfImport() {
        let code = """
            import React from "react"
            import type { User } from './types'
            import {
              a,
            } from "@/lib/a";
            export * from "./b"
            export type { C } from "./c"
            const d = require("./d")
            const E = dynamic(() => import("./e"))
            // import no from "./comment"
            const text = "import no from './string'"
            function Page() { return <p>Don't import from here</p> }
            import './styles.css'
            """
        let found = ImportScanner.imports(in: code, fileName: "page.tsx")
        #expect(found.map(\.specifier) == ["react", "./types", "@/lib/a", "./b", "./c", "./d", "./e", "./styles.css"])
        #expect(found.map(\.isTypeOnly) == [false, true, false, false, true, false, false, false])
        #expect(found.map(\.line) == [0, 1, 4, 5, 6, 7, 8, 12])
    }

    @Test func readsTypeScriptCasts() {
        let found = ImportScanner.imports(in: "const a = <string>b\nimport c from './c'", fileName: "a.ts")
        #expect(found.map(\.specifier) == ["./c"])
    }
}
