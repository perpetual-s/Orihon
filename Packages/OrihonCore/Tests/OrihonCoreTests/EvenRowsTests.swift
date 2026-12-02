import Testing
@testable import OrihonCore

@Suite("Even rows")
struct EvenRowsTests {
    @Test("The twelve colour choices always fill whole rows, whatever fits across")
    func twelveFillWholeRows() {
        for fitting in 1...40 {
            let columns = EvenRows.columns(count: 12, fitting: fitting)
            #expect(12 % columns == 0, "\(fitting) fitting gave \(columns) a row")
            #expect(columns <= max(fitting, 1))
        }
    }

    @Test("As many to a row as fit, down to the fewest rows, then evened out")
    func examples() {
        #expect(EvenRows.columns(count: 12, fitting: 12) == 12)
        #expect(EvenRows.columns(count: 12, fitting: 20) == 12)
        #expect(EvenRows.columns(count: 12, fitting: 7) == 6)
        #expect(EvenRows.columns(count: 12, fitting: 5) == 4)
        #expect(EvenRows.columns(count: 12, fitting: 3) == 3)
        #expect(EvenRows.columns(count: 12, fitting: 1) == 1)
        // A count with no handy divisor still gets rows as even as they can be.
        #expect(EvenRows.columns(count: 13, fitting: 7) == 7)
        #expect(EvenRows.columns(count: 13, fitting: 6) == 5)
    }

    @Test("Never more to a row than fit, and never none")
    func bounds() {
        #expect(EvenRows.columns(count: 0, fitting: 5) == 1)
        #expect(EvenRows.columns(count: 5, fitting: 0) == 1)
        #expect(EvenRows.columns(count: 5, fitting: -3) == 1)
        for count in 1...30 {
            for fitting in 1...30 {
                let columns = EvenRows.columns(count: count, fitting: fitting)
                #expect(columns >= 1 && columns <= min(count, fitting))
                // The same number of rows as the most that fit would need.
                let fewest = (count + min(fitting, count) - 1) / min(fitting, count)
                #expect((count + columns - 1) / columns == fewest)
            }
        }
    }
}
