import Testing
@testable import Syntax

struct ExportScannerTests {
    @Test func readsExportsAndWhatIsTaken() {
        let module = ExportScanner.scan("""
            import def, { a as b, c } from "./x";
            import * as all from "./y";
            export const one = 1, two = 2;
            export function three() {}
            export type Four = string;
            export default function five() {}
            export { six as seven };
            export * from "./z";
            const lazy = () => import("./w");
            """, fileName: "a.ts")
        #expect(module.exports.map(\.name) == ["one", "two", "three", "Four", "seven"])
        #expect(module.uses == ["./x": ["default", "a", "c"], "./y": ["*"], "./z": ["*"], "./w": ["*"]])
    }
}
