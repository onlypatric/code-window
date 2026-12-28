import Testing
@testable import Workspace

struct ShellEnvironmentTests {
    @Test func ignoresWhatStartupFilesPrint() {
        #expect(ShellEnvironment.parse("Hi##PATH=/a\0E=\0Q=a=b\0L=x\ny\0##", mark: "##")
            == ["PATH": "/a", "E": "", "Q": "a=b", "L": "x\ny"])
        #expect(ShellEnvironment.parse("nothing", mark: "##") == nil)
    }
}
