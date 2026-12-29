import Foundation
import Testing
@testable import Workspace

struct ReactSourceTests {
    private let text = """
    import x from "y"
    const COLORS = ["a"]

    function Row({ label }) {
      return <li>{label}</li>
    }

    export function List() {
      return <Row label="One" count={3} active {...rest} data={{ "a": 1 }} on={() => go()} />
    }

    export default function CartPage() {
      return <List />
    }
    """

    private func component(on word: String) -> ReactSource.Component? {
        ReactSource.component(at: (text as NSString).range(of: word).location, in: text)
    }

    @Test func findsTheComponentAroundAPlace() {
        #expect(component(on: "<li>") == .init(name: "Row", export: nil))
        #expect(component(on: "count={3}") == .init(name: "List", export: "List"))
        #expect(component(on: "CartPage") == .init(name: "CartPage", export: "default"))
        // Above every component, the default one.
        #expect(component(on: "import")?.name == "CartPage")
        #expect(ReactSource.components(in: "const A = () => 1\nexport default memo(A)").first?.component.export == "default")
        #expect(ReactSource.components(in: "export default () => <p/>").first?.component == .init(name: nil, export: "default"))
    }

    @Test func readsTheValuesOfAnElement() {
        let location = (text as NSString).range(of: "<Row").location + 2
        guard case .usage(let usage) = ReactSource.target(at: location, in: text) else { Issue.record("not a usage"); return }
        #expect(usage.name == "Row")
        #expect(usage.props == ["label": "\"One\"", "count": "3", "active": "true", "data": "{ \"a\": 1 }"])
    }

    @Test func tellsPagesFromParts() {
        let main = ReactSource.Component(name: "Cart", export: "default")
        #expect(ReactSource.isPage(main, at: "src/app/cart/page.tsx"))
        #expect(ReactSource.isPage(main, at: "src/screens/Cart.tsx"))
        #expect(!ReactSource.isPage(main, at: "src/components/Cart.tsx"))
        #expect(!ReactSource.isPage(.init(name: "Price", export: nil), at: "src/app/cart/page.tsx"))
        #expect(!ReactSource.isPage(.init(name: "Row", export: "Row"), at: "src/screens/Cart.tsx"))
    }
}
