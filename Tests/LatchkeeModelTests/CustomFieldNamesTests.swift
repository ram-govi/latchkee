import LatchkeeModel
import Testing

@Suite("Custom field names (Decision 16)")
struct CustomFieldNamesTests {
    typealias Row = CustomFieldNames.Row

    @Test func validNamesHaveNoProblems() {
        let rows = [Row(originalName: "PIN", name: "PIN"), Row(originalName: nil, name: " Recovery code ")]
        #expect(CustomFieldNames.problems(rows) == [nil, nil])
    }

    @Test func emptyStandardAndDuplicateNames() {
        let rows = [
            Row(originalName: nil, name: "  "),
            Row(originalName: nil, name: "Password"),
            Row(originalName: "A", name: "A"),
            Row(originalName: nil, name: "A "),
        ]
        #expect(CustomFieldNames.problems(rows) == [.empty, .standard("Password"), .duplicate("A"), .duplicate("A")])
    }

    @Test func standardNameInOtherCaseIsAllowed() {
        #expect(CustomFieldNames.problems([Row(originalName: nil, name: "password")]) == [nil])
    }

    @Test func swappingTwoNamesIsRefused() {
        let rows = [Row(originalName: "A", name: "B"), Row(originalName: "B", name: "A")]
        #expect(CustomFieldNames.problems(rows) == [.swap, .swap])
    }

    @Test func renameOntoANameBeingRenamedAwayIsRefused() {
        let rows = [Row(originalName: "A", name: "C"), Row(originalName: "B", name: "A")]
        #expect(CustomFieldNames.problems(rows) == [nil, .swap])
    }

    /// Renames run before new fields are added, so a new row may reuse the name.
    @Test func newRowMayTakeARenamedAwayName() {
        let rows = [Row(originalName: "A", name: "C"), Row(originalName: nil, name: "A")]
        #expect(CustomFieldNames.problems(rows) == [nil, nil])
    }

    /// Removed rows are gone from the form, so their names are free again.
    @Test func renameOntoARemovedNameIsAllowed() {
        #expect(CustomFieldNames.problems([Row(originalName: "B", name: "A")]) == [nil])
    }
}
