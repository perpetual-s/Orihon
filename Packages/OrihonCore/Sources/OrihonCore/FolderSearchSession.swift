import Foundation

/// The bookkeeping of one listing's search of the folders below it: which walk and which match
/// are the current ones, what is shown, and what a lock takes away.
///
/// It does no work itself. Each event returns the work to stop and start (`Work`); whoever runs
/// that work reports back with `walkFinished` and `matchFinished`, and a report from work that is
/// no longer current is dropped. It is kept apart from the screen so that the rule that matters
/// most can be tested: a folder locked while a walk or a match is running is in neither the index
/// nor the results afterwards, in whatever order the lock, the walk, the match and the typing
/// happen.
public struct FolderSearchSession: Sendable {
    /// Work for the owner to carry out: the stops first, then the starts.
    public struct Work: Sendable {
        /// Stop the running walk and let go of it; its index is not wanted.
        public var cancelsWalk = false
        /// Start a walk, and report it with this generation.
        public var walk: Int?
        /// Stop the running match and let go of it.
        public var cancelsMatch = false
        /// Start this match.
        public var match: Match?

        public init() {}

        fileprivate func adding(_ other: Work) -> Work {
            var work = self
            work.cancelsWalk = cancelsWalk || other.cancelsWalk
            work.walk = other.walk ?? walk
            work.cancelsMatch = cancelsMatch || other.cancelsMatch
            work.match = other.match ?? match
            return work
        }
    }

    /// A match to run off the main thread: `index.matches(LibrarySearch(query), limit:)`.
    public struct Match: Sendable {
        public let index: FolderIndex
        public let query: String
        public let generation: Int
    }

    /// What the listing shows under its own matches.
    public struct Shown: Sendable {
        /// In the index's order, at most the match's limit.
        public let folders: [FolderIndex.Folder]
        /// More folders matched than are shown.
        public let isCapped: Bool
        /// The folders below are still being read, or the results are not yet the current query's.
        public let isReading: Bool
        /// A bound of the walk left folders out (`FolderIndex.isCut`).
        public let isCut: Bool

        /// Whether there is anything to show under a heading: results, or a search still running.
        public var hasResults: Bool { isReading || !folders.isEmpty }
    }

    /// The walked folder's path below Documents, `""` for Documents itself.
    public let rootPath: String
    /// `nil` until the first walk ends.
    public private(set) var index: FolderIndex?
    public private(set) var isWalking = false

    /// The latest results and the query they are for.
    private var results: (query: String, folders: [FolderIndex.Folder], isCapped: Bool)?
    private var query = ""
    /// The library may have changed since the index was walked.
    private var isStale = false
    private var walkGeneration = 0
    private var matchGeneration = 0
    /// Folders locked while a walk ran, with that walk's generation: it may still have found them.
    private var lockedDuringWalks: [(path: String, walkGeneration: Int)] = []

    public init(rootPath: String) {
        self.rootPath = rootPath
    }

    /// What to show for `query`; `nil` for a blank query, which searches nothing below.
    public func shown(for query: String) -> Shown? {
        guard !LibrarySearch(query).isEmpty else { return nil }
        let current = results?.query == query ? results : nil
        return Shown(
            // Until the current query's results arrive, the last ones stay, so typing does not
            // flash the section empty between keystrokes.
            folders: results?.folders ?? [],
            isCapped: current?.isCapped ?? false,
            isReading: isWalking || current == nil,
            isCut: index?.isCut ?? false)
    }

    /// `folder`'s path below Documents (`FolderIndex.relativePath(of:)`).
    public func relativePath(of folder: FolderIndex.Folder) -> String {
        BookID.childPath(of: rootPath, named: folder.path)
    }

    // MARK: Events

    /// The listing's search field opened: the folders below are read now unless they are already.
    public mutating func searchOpened() -> Work {
        (index == nil || isStale) && !isWalking ? startWalk() : Work()
    }

    public mutating func queryChanged(to query: String) -> Work {
        self.query = query
        if LibrarySearch(query).isEmpty {
            matchGeneration += 1
            results = nil
            var work = Work()
            work.cancelsMatch = true
            return work
        }
        return searchOpened().adding(startMatch())
    }

    /// The listing's own refresh triggers fired: folders may have been added, moved or removed.
    public mutating func libraryMayHaveChanged() -> Work {
        guard index != nil || isWalking else { return Work() }
        guard LibrarySearch(query).isEmpty else { return startWalk() }
        // Nothing below is on screen: read again when the search is next used. No walk is left
        // for the locked paths to be taken out of, so they are not kept either.
        walkGeneration += 1
        isWalking = false
        isStale = true
        lockedDuringWalks = []
        var work = Work()
        work.cancelsWalk = true
        return work
    }

    /// The folder at `lockedPath` below Documents is now locked: it leaves the index and the
    /// results at once, and the walk and the match that are running cannot bring it back.
    public mutating func folderWasLocked(atPath lockedPath: String) -> Work {
        if isWalking { lockedDuringWalks.append((lockedPath, walkGeneration)) }
        index = index?.removingFolder(atOrBelow: lockedPath)
        if let results {
            let kept = results.folders.filter { !BookID.isPath(relativePath(of: $0), atOrBelow: lockedPath) }
            self.results = (results.query, kept, results.isCapped)
        }
        // A match running over the index as it was could bring the folder back; this one cannot.
        return startMatch()
    }

    /// The walk of `generation` ended with `walked`, or with `nil` if it was stopped or failed.
    /// Returns the work that follows when its index was taken, and `nil` when it was dropped: a
    /// newer walk, or a change that made this one stale, has replaced it.
    public mutating func walkFinished(_ walked: FolderIndex?, generation: Int) -> Work? {
        guard generation == walkGeneration else { return nil }
        isWalking = false
        let lockedMeanwhile = lockedDuringWalks.filter { $0.walkGeneration >= generation }
        lockedDuringWalks = []
        guard var walked else { return nil }
        for locked in lockedMeanwhile {
            walked = walked.removingFolder(atOrBelow: locked.path)
        }
        index = walked
        return startMatch()
    }

    /// `match` ended with `found`. Only the latest match's results are kept.
    public mutating func matchFinished(_ found: FolderIndex.Matches, of match: Match) {
        guard match.generation == matchGeneration else { return }
        results = (match.query, found.folders, found.isCapped)
    }

    // MARK: Work

    private mutating func startWalk() -> Work {
        walkGeneration += 1
        isWalking = true
        isStale = false
        var work = Work()
        work.cancelsWalk = true
        work.walk = walkGeneration
        return work
    }

    /// The current query matched against the index as it is now; whatever match was running is
    /// stopped and its results will be dropped.
    private mutating func startMatch() -> Work {
        matchGeneration += 1
        var work = Work()
        work.cancelsMatch = true
        if let index, !LibrarySearch(query).isEmpty {
            work.match = Match(index: index, query: query, generation: matchGeneration)
        }
        return work
    }
}

extension FolderSearchSession {
    /// The locked paths still held for a running walk, for tests: none may outlive the walk.
    var pathsHeldForRunningWalk: [String] {
        lockedDuringWalks.map(\.path)
    }
}
