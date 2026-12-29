import Testing
@testable import Workspace

struct PythonProjectTests {
    private let text = """
    import pytest

    class TestCart:
        def test_total(self):
            total = 1

            assert total

        def helper(self):
            pass

    @pytest.mark.slow
    def test_empty():
        def inner():
            pass
        assert True

    def build():
        return 1
    """

    @Test(arguments: [(2, "TestCart"), (3, "TestCart::test_total"), (6, "TestCart::test_total"), (9, "TestCart"),
                      (12, "test_empty"), (15, "test_empty"), (18, nil), (0, nil)] as [(Int, String?)])
    func findsTheTestAroundALine(line: Int, name: String?) {
        #expect(PythonProject.test(at: line, in: text) == name)
    }
}
