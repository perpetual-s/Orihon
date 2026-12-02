/// How many cells of one width go in a row so the rows come out as even as the width allows: the
/// fewest rows the cells fit in, with as few to a row as still keeps that many rows. Settings lays
/// out the colour themes this way, so twelve choices make rows of 12, 6, 4, 3, 2 or 1 and the last
/// row is never short (docs/design.md, "Colors").
public enum EvenRows {
    /// Cells to a row for `count` cells when at most `fitting` fit across, `fitting` at least 1.
    public static func columns(count: Int, fitting: Int) -> Int {
        guard count > 0 else { return 1 }
        let fitting = min(max(fitting, 1), count)
        let rows = (count + fitting - 1) / fitting
        return (count + rows - 1) / rows
    }
}
