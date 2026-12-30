import Foundation
import Testing
@testable import Workspace

struct ProjectNavigationTests {
    @Test func namesEnoughOfTheFolderToTellFilesApart() {
        let hints = ProjectNavigation.hints(for: [
            "app/shop/page.tsx", "app/blog/page.tsx", "app/shop/[id]/page.tsx",
            "app/shop/_components/cart/index.tsx", "admin/shop/_components/cart/index.tsx",
            "lib/money.ts", "lib/a/date.ts", "lib/b/date.ts",
        ])
        #expect(hints["app/shop/page.tsx"] == "shop")
        #expect(hints["app/shop/[id]/page.tsx"] == "shop/[id]")
        #expect(hints["app/shop/_components/cart/index.tsx"] == "app/shop/_components/cart")
        #expect(hints["lib/money.ts"] == nil)
        #expect(hints["lib/a/date.ts"] == "a")
    }

    @Test func findsWhatBelongsTogether() {
        let paths = [
            "app/shop/cart/page.tsx", "ui/shop/cart/index.tsx", "app/shop/_server/cart/totals.ts",
            "app/shop/_server/cart/__tests__/totals.test.ts", "app/blog/page.tsx", "app/shop/README.md",
        ]
        let related = ProjectNavigation.related(to: "app/shop/_server/cart/totals.ts", among: paths, graph: nil)
        #expect(related.map(\.role) == [.test, .sibling, .sibling, .readme])
        #expect(related.first?.path == "app/shop/_server/cart/__tests__/totals.test.ts")
        #expect(Set(related.dropFirst().prefix(2).map(\.path)) == ["app/shop/cart/page.tsx", "ui/shop/cart/index.tsx"])
    }

    @Test func findsTheFileThatServesAnAddress() {
        let routes = [
            ("/shop", "app/shop/page.tsx"), ("/shop/[id]", "app/shop/[id]/page.tsx"),
            ("/shop/new", "app/shop/new/page.tsx"), ("/api/cart/[[...rest]]", "app/api/cart/[[...rest]]/route.ts"),
            ("/shop", "app/shop/layout.tsx"),
        ].map { ImportGraph.Route(address: $0.0, path: $0.1) }
        #expect(ProjectNavigation.file(serving: "/shop?tab=1", routes: routes) == "app/shop/page.tsx")
        #expect(ProjectNavigation.file(serving: "/shop/new", routes: routes) == "app/shop/new/page.tsx")
        #expect(ProjectNavigation.file(serving: "/shop/${id}", routes: routes) == "app/shop/[id]/page.tsx")
        #expect(ProjectNavigation.file(serving: "/api/cart/a/b", routes: routes) == "app/api/cart/[[...rest]]/route.ts")
        #expect(ProjectNavigation.file(serving: "/nowhere", routes: routes) == nil)
        #expect(ProjectNavigation.file(serving: "not an address", routes: routes) == nil)
    }

    @Test func namesTheTestAroundALine() {
        let text = """
            describe("cart", () => {
              it("adds (two) things", () => {
                expect(1).toBe(1)
              })

              const x = 1
            })
            """
        #expect(ProjectNavigation.testName(at: 2, in: text) == "adds (two) things")
        #expect(ProjectNavigation.testName(at: 5, in: text) == "cart")
        #expect(ProjectNavigation.testName(at: 0, in: text) == "cart")
    }
}
