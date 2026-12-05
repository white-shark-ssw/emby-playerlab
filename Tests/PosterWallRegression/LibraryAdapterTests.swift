import XCTest
import SwiftUI
import UIKit

@MainActor
final class LibraryAdapterTests: XCTestCase {
    private func client() -> EmbyAPIClient { EmbyAPIClient(baseURL: URL(string: "https://\(UUID().uuidString).example.test")!) }
    private func item(_ id: String, type: String = "Movie", collectionType: String? = "movies") -> LibraryItem {
        var json: [String: Any] = ["Id": id, "Name": id, "Type": type, "ProductionYear": 2026, "RunTimeTicks": 1000, "PrimaryImageItemId": "parent", "SeriesPrimaryImageTag": "parent-tag", "ImageTags": ["Primary": "own-tag"], "UserData": ["Played": true, "UnplayedItemCount": 3, "PlaybackPositionTicks": 500]]
        if let collectionType { json["CollectionType"] = collectionType }
        let data = try! JSONSerialization.data(withJSONObject: json)
        return try! JSONDecoder().decode(LibraryItem.self, from: data)
    }
    private func page(_ values: [LibraryItem], total: Int) -> EmbyItemPage {
        let object: [String: Any] = ["Items": values.map { ["Id": $0.id, "Name": $0.name, "Type": $0.type ?? "Movie"] }, "TotalRecordCount": total]
        return try! JSONDecoder().decode(EmbyItemPage.self, from: JSONSerialization.data(withJSONObject: object))
    }
    private func wait(_ count: Int, _ source: EmbyAPIClient) async -> Bool {
        for _ in 0..<1000 { if source.requests.count >= count { return true }; try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTFail("Network boundary not reached"); return false
    }

    func testPagedLibraryAdaptersKeepTypesScopeRawFrontierAndSuccessfulPopQuery() async {
        for (tab, type, filters) in [(V3LibraryTab.trailers, "Trailer", [String]()), (.collections, "BoxSet", []), (.favorites, "Movie", ["IsFavorite"])] {
            let source = client()
            // Use a unique cache/network identity for each original owner.
            let owner = V3LibraryBrowserViewModel(library: item("lib"), client: source)
            let initial = Task { await owner.load(tab: tab) }
            guard await wait(1, source) else { return }
            let first = source.requests[0]
            XCTAssertEqual(first.parent, "lib"); XCTAssertEqual(first.limit, 60); XCTAssertTrue(first.recursive)
            XCTAssertEqual(first.types, [type]); XCTAssertEqual(first.filters, filters)
            XCTAssertEqual(first.sort, "DateCreated,SortName"); XCTAssertEqual(first.order, "Descending")
            source.requests[0].continuation.resume(returning: page([item("a", type: type), item("a", type: type), item("wrong", type: "Person")], total: 100))
            await initial.value
            let replacement = owner.replacement(for: tab), revision = owner.revision(for: tab)
            let more = Task { await owner.loadNextPage(tab: tab) }
            guard await wait(2, source) else { return }
            XCTAssertEqual(source.requests[1].start, 3, "Frontier counts raw server records, not filtered/deduplicated cards")
            source.requests[1].continuation.resume(returning: page([item("a", type: type), item("b", type: type)], total: 5))
            await more.value
            XCTAssertEqual(owner.items(for: tab).map(\.id), ["a", "b"]); XCTAssertFalse(owner.hasMore(tab: tab))
            XCTAssertEqual(owner.replacement(for: tab), replacement); XCTAssertGreaterThan(owner.revision(for: tab), revision)
            await owner.load(tab: tab); XCTAssertEqual(source.requests.count, 2)
            // Explicit tab switch still refreshes the returning tab, as before native presentation.
            await owner.load(tab: .genres)
            let switched = Task { await owner.load(tab: tab) }
            guard await wait(3, source) else { return }
            XCTAssertEqual(source.requests[2].start, 0)
            source.requests[2].continuation.resume(throwing: URLError(.notConnectedToInternet)); await switched.value
            XCTAssertEqual(owner.items(for: tab).map(\.id), ["a", "b"])
        }
    }

    func testNewTabSortRejectsSupersededResponseAndRefreshChangesReplacement() async {
        let source = client()
        let model = V3LibraryBrowserViewModel(library: item("lib"), client: source)
        let old = Task { await model.load(tab: .collections) }
        guard await wait(1, source) else { return }
        let sorted = Task { await model.changeSort(to: "SortName", tab: .collections) }
        guard await wait(2, source) else { return }
        XCTAssertEqual(source.requests[1].sort, "SortName"); XCTAssertEqual(source.requests[1].order, "Ascending")
        source.requests[1].continuation.resume(returning: page([item("new", type: "BoxSet")], total: 1)); await sorted.value
        let revision = model.revision(for: .collections), replacement = model.replacement(for: .collections)
        source.requests[0].continuation.resume(returning: page([item("old", type: "BoxSet")], total: 1)); await old.value
        XCTAssertEqual(model.items(for: .collections).map(\.id), ["new"]); XCTAssertEqual(model.revision(for: .collections), revision)
        await model.load(tab: .collections); XCTAssertEqual(source.requests.count, 2)
        let refresh = Task { await model.refresh(tab: .collections) }
        guard await wait(3, source) else { return }
        source.requests[2].continuation.resume(returning: page([item("refreshed", type: "BoxSet")], total: 1)); await refresh.value
        XCTAssertGreaterThan(model.replacement(for: .collections), replacement)
    }

    func testMixedAndTVLibrariesUseCompoundSortKeysOrderDefaultsAndPreferencePersistence() async {
        for collectionType in ["mixed", nil] as [String?] {
            let source = client()
            let library = item("lib-\(collectionType ?? "nil")", type: "CollectionFolder", collectionType: collectionType)
            let model = V3LibraryBrowserViewModel(library: library, client: source)
            XCTAssertFalse(model.supportsContentAddedSort)
            let initial = Task { await model.load(tab: .items) }
            guard await wait(1, source) else { return }
            XCTAssertEqual(source.requests[0].sort, "DateCreated,SortName")
            XCTAssertEqual(source.requests[0].order, "Descending")
            source.requests[0].continuation.resume(returning: page([item("a")], total: 1)); await initial.value

            let premiere = Task { await model.changeSort(to: "PremiereDate", tab: .items) }
            guard await wait(2, source) else { return }
            XCTAssertEqual(source.requests[1].sort, "ProductionYear,PremiereDate,SortName")
            XCTAssertEqual(source.requests[1].order, "Descending")
            source.requests[1].continuation.resume(returning: page([item("c")], total: 1)); await premiere.value

            let ascending = Task { await model.changeSortOrder(to: .ascending, tab: .items) }
            guard await wait(3, source) else { return }
            XCTAssertEqual(source.requests[2].sort, "ProductionYear,PremiereDate,SortName")
            XCTAssertEqual(source.requests[2].order, "Ascending")
            source.requests[2].continuation.resume(returning: page([item("d")], total: 1)); await ascending.value

            // D017: a new page owner restores the persisted user sort preference even when a disk snapshot exists.
            let reopened = V3LibraryBrowserViewModel(library: library, client: source)
            XCTAssertEqual(reopened.sortBy, "PremiereDate")
            XCTAssertEqual(reopened.sortOrder, .ascending)
            let reload = Task { await reopened.load(tab: .items) }
            guard await wait(4, source) else { return }
            XCTAssertEqual(source.requests[3].sort, "ProductionYear,PremiereDate,SortName")
            XCTAssertEqual(source.requests[3].order, "Ascending")
            source.requests[3].continuation.resume(returning: page([item("e")], total: 1)); await reload.value
        }

        // TV Shows libraries default to DateCreated,SortName and expose explicit DateLastContentAdded for series tabs.
        let tvSource = client()
        let tvLibrary = item("lib-tv", type: "CollectionFolder", collectionType: "tvshows")
        let tvModel = V3LibraryBrowserViewModel(library: tvLibrary, client: tvSource)
        XCTAssertTrue(tvModel.supportsContentAddedSort)
        let tvInitial = Task { await tvModel.load(tab: .items) }
        guard await wait(1, tvSource) else { return }
        XCTAssertEqual(tvSource.requests[0].sort, "DateCreated,SortName")
        XCTAssertEqual(tvSource.requests[0].order, "Descending")
        tvSource.requests[0].continuation.resume(returning: page([item("s1", type: "Series")], total: 1)); await tvInitial.value

        let episodeAdded = Task { await tvModel.changeSort(to: "DateLastContentAdded", tab: .items) }
        guard await wait(2, tvSource) else { return }
        XCTAssertEqual(tvSource.requests[1].sort, "DateLastContentAdded,DateCreated,SortName")
        XCTAssertEqual(tvSource.requests[1].order, "Descending")
        tvSource.requests[1].continuation.resume(returning: page([item("s2", type: "Series")], total: 1)); await episodeAdded.value

        let tvCollections = Task { await tvModel.load(tab: .collections) }
        guard await wait(3, tvSource) else { return }
        XCTAssertEqual(tvSource.requests[2].sort, "DateCreated,SortName")
        tvSource.requests[2].continuation.resume(returning: page([item("b", type: "BoxSet")], total: 1)); await tvCollections.value
    }

    func testImmersiveNavigationAppearanceConfiguresDestinationOnceWithoutSnapshotOrRestoreRace() {
        let libraryVC = UIViewController()
        let detailVC = UIViewController()
        let nav = UINavigationController(rootViewController: libraryVC)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 800))
        window.rootViewController = nav
        window.makeKeyAndVisible()
        libraryVC.loadViewIfNeeded(); libraryVC.view.layoutIfNeeded()
        let initialLibrarySubviews = libraryVC.view.subviews.count
        XCTAssertNil(libraryVC.navigationItem.standardAppearance)

        let bridge = ImmersiveNavigationAppearanceViewController()
        detailVC.addChild(bridge)
        detailVC.view.addSubview(bridge.view)
        bridge.didMove(toParent: detailVC)

        nav.pushViewController(detailVC, animated: false)
        nav.view.layoutIfNeeded()

        XCTAssertNotNil(detailVC.navigationItem.standardAppearance)
        XCTAssertNil(detailVC.navigationItem.standardAppearance?.backgroundEffect)
        XCTAssertEqual(detailVC.navigationItem.standardAppearance?.backButtonAppearance.normal.titlePositionAdjustment, UIOffset(horizontal: -1000, vertical: 0))
        XCTAssertNotNil(detailVC.navigationItem.scrollEdgeAppearance)
        XCTAssertNil(detailVC.navigationItem.scrollEdgeAppearance?.backgroundEffect)
        XCTAssertNil(libraryVC.navigationItem.standardAppearance, "Previous VC navigationItem must remain untouched")
        XCTAssertEqual(libraryVC.view.subviews.count, initialLibrarySubviews, "No snapshot overlay may be added to previous VC")

        // Pushing another destination and returning keeps detailVC's transparent appearance intact without restore churn.
        let childVC = UIViewController()
        nav.pushViewController(childVC, animated: false)
        nav.view.layoutIfNeeded()
        XCTAssertNotNil(detailVC.navigationItem.standardAppearance)
        XCTAssertNil(detailVC.navigationItem.standardAppearance?.backgroundEffect)
        XCTAssertNil(childVC.navigationItem.standardAppearance)
        nav.popViewController(animated: false)
        nav.view.layoutIfNeeded()
        XCTAssertNotNil(detailVC.navigationItem.standardAppearance)
        XCTAssertNil(detailVC.navigationItem.standardAppearance?.backgroundEffect)

        nav.popViewController(animated: false)
        nav.view.layoutIfNeeded()
        XCTAssertNil(libraryVC.navigationItem.standardAppearance)
        XCTAssertEqual(libraryVC.view.subviews.count, initialLibrarySubviews)
        window.isHidden = true
    }

    func testGenreResultKeepsNamedFilterAscendingSortDedupAndFailedAppend() async {
        let source = client()
        let owner = V3LibraryGenreGridViewModel(library: item("lib"), genre: item("Drama", type: "Genre"), client: source)
        let first = Task { await owner.refresh() }
        guard await wait(1, source) else { return }
        let query = source.requests[0]
        XCTAssertEqual(query.parent, "lib"); XCTAssertEqual(query.genres, ["Drama"]); XCTAssertEqual(query.types, ["Movie"])
        XCTAssertEqual(query.sort, "SortName"); XCTAssertEqual(query.order, "Ascending"); XCTAssertEqual(query.limit, 60)
        query.continuation.resume(returning: page([item("a"), item("a")], total: 5)); await first.value
        let replacement = owner.posterReplacement
        let failed = Task { await owner.loadNextPage() }
        guard await wait(2, source) else { return }; XCTAssertEqual(source.requests[1].start, 2)
        source.requests[1].continuation.resume(throwing: URLError(.notConnectedToInternet)); await failed.value
        XCTAssertEqual(owner.items.map(\.id), ["a"]); XCTAssertEqual(owner.posterReplacement, replacement)
        let retry = Task { await owner.loadNextPage() }
        guard await wait(3, source) else { return }; XCTAssertEqual(source.requests[2].start, 2)
        source.requests[2].continuation.resume(returning: page([item("a"), item("b"), item("c")], total: 5)); await retry.value
        XCTAssertEqual(owner.items.map(\.id), ["a", "b", "c"]); XCTAssertFalse(owner.hasMore)
        XCTAssertEqual(owner.posterReplacement, replacement)
    }

    func testFolderOwnerUsesExactParentUnpagedAndRetainsMixedRowsOnReturnAndFailure() async {
        let source = client()
        source.folderResponses["child"] = .success([item("sub", type: "CollectionFolder"), item("movie"), item("episode", type: "Episode")])
        let model = V3LibraryFolderBrowserViewModel(folder: item("child", type: "Folder"), client: source)
        await model.load(); let revision = model.posterRevision
        await model.load(); XCTAssertEqual(source.folderRequests, ["child"]); XCTAssertEqual(model.posterRevision, revision)
        XCTAssertEqual(model.items.map(\.id), ["sub", "movie", "episode"])
        XCTAssertTrue(v3LibraryIsBrowsableFolder(model.items[0])); XCTAssertFalse(v3LibraryIsBrowsableFolder(model.items[1])); XCTAssertFalse(v3LibraryIsBrowsableFolder(model.items[2]))
        XCTAssertTrue(v3LibraryIsBrowsableFolder(item("f", type: "fOlDeR")))
        source.folderResponses["child"] = .failure(URLError(.notConnectedToInternet)); await model.load(force: true)
        XCTAssertEqual(source.folderRequests, ["child", "child"]); XCTAssertEqual(model.posterRevision, revision); XCTAssertNotNil(model.errorMessage)
        XCTAssertTrue(source.requests.isEmpty, "No paging API is introduced for folder children")
    }

    func testCoverQueriesHaveSuccessfulReturnValidityAndFailedFirstLoadRetries() async {
        let source = client()
        let owner = V3LibraryBrowserViewModel(library: item("lib"), client: source)
        source.genreResponse = .failure(URLError(.notConnectedToInternet)); await owner.load(tab: .genres)
        source.genreResponse = .success([item("Drama", type: "Genre")]); await owner.load(tab: .genres)
        let revision = owner.genreRevision; await owner.load(tab: .genres)
        XCTAssertEqual(source.genreRequests.count, 2); XCTAssertEqual(owner.genreRevision, revision)
        XCTAssertEqual(source.genreRequests[1].0, "lib"); XCTAssertEqual(source.genreRequests[1].1, ["Movie"])
        source.folderResponses["lib"] = .success([item("folder", type: "Folder"), item("movie")]); await owner.load(tab: .folders)
        await owner.load(tab: .folders); XCTAssertEqual(source.folderRequests, ["lib"])
        await owner.load(tab: .genres); XCTAssertEqual(source.genreRequests.count, 3, "Explicit tab change reloads the original cover query")
    }

    func testGenreAndFolderCardsUseOwnImageNoMediaBadgesAndReuseRestoresMedia() {
        let source = client(), value = item("genre", type: "Genre")
        let media = EmbyPosterRecord(item: value, client: source, pixelWidth: 400)
        let genre = EmbyPosterRecord(item: value, client: source, pixelWidth: 400, kind: .genre)
        XCTAssertEqual(genre.imageRequest.key.itemID, "genre"); XCTAssertEqual(genre.imageRequest.key.tag, value.primaryImageTag)
        XCTAssertNil(genre.year); XCTAssertEqual(genre.progress, 0); XCTAssertEqual(genre.unplayed, 0); XCTAssertFalse(genre.played)
        XCTAssertEqual(media.year, "2026"); XCTAssertEqual(media.unplayed, 3)
        XCTAssertEqual(media.progress, 0.5)
        let inherited = try! JSONDecoder().decode(LibraryItem.self, from: JSONSerialization.data(withJSONObject: ["Id": "inherited", "Name": "Inherited", "PrimaryImageItemId": "parent", "SeriesPrimaryImageTag": "parent-tag"]))
        XCTAssertEqual(EmbyPosterRecord(item: inherited, client: source, pixelWidth: 400).imageRequest.key.itemID, "parent")
        XCTAssertEqual(EmbyPosterRecord(item: inherited, client: source, pixelWidth: 400, kind: .genre).imageRequest.key.itemID, "inherited")
        XCTAssertNil(EmbyPosterRecord(item: inherited, client: source, pixelWidth: 400, kind: .folder).imageRequest.key.tag)
        let cell = EmbyPosterCell(); cell.configure(genre); XCTAssertEqual(cell.accessibilityLabel, "genre")
        cell.configure(media); XCTAssertEqual(cell.record?.kind, .media); XCTAssertEqual(cell.accessibilityLabel, "genre, 2026")
        cell.configure(EmbyPosterRecord(item: value, client: source, pixelWidth: 400, kind: .folder)); XCTAssertEqual(cell.record?.kind, .folder)
        XCTAssertEqual(EmbyPosterWallContent.folders.kind(for: item("f", type: "Folder")), .folder)
        XCTAssertEqual(EmbyPosterWallContent.folders.kind(for: item("e", type: "Episode")), .media)
        cell.deactivate()
    }

    func testMixedRowsKeepTallestGeometryAndSameCountQueryCannotKeepOldCards() {
        let source = client(), controller = EmbyPosterWallController()
        controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 430, height: 800); controller.viewDidLayoutSubviews()
        func update(_ values: [LibraryItem], content: EmbyPosterWallContent, query: String) {
            controller.update(EmbyPosterWall(items: values, revision: 1, replacement: 1, client: source, content: content, queryIdentity: query, isLoading: false, hasLoaded: true, error: nil, emptyText: "empty", bottomPadding: 86, isActive: true, onApproachingEnd: {}, onRefresh: {}, onSelect: { _ in }))
            controller.collection.layoutIfNeeded()
        }
        update([item("a", type: "Folder"), item("b"), item("c", type: "Folder"), item("d", type: "Folder")], content: .folders, query: "root")
        let first = controller.collectionView(controller.collection, layout: controller.collection.collectionViewLayout, sizeForItemAt: IndexPath(item: 0, section: 0))
        let last = controller.collectionView(controller.collection, layout: controller.collection.collectionViewLayout, sizeForItemAt: IndexPath(item: 3, section: 0))
        XCTAssertEqual(first.height - last.height, 18)
        update([item("different", type: "Genre")], content: .genres, query: "genres")
        XCTAssertEqual(controller.records[0].kind, .genre)
        update([item("new", type: "Genre")], content: .genres, query: "other-library")
        XCTAssertTrue(controller.records[0].id.hasSuffix("|new")); XCTAssertEqual(controller.records[0].name, "new")
        controller.dispose()
    }

    func testLibraryPreferenceReconciliationFollowsEmbyOrderWithoutCustomOrder() {
        let views = [
            item("a", type: "CollectionFolder", collectionType: "movies"),
            item("b", type: "CollectionFolder", collectionType: "music"),
            item("c", type: "CollectionFolder", collectionType: "tvshows"),
            item("d", type: "CollectionFolder", collectionType: "mixed")
        ]
        let saved = [
            V3HomeLibraryPreference(libraryID: "c", name: "Old C", collectionType: "tvshows", primaryImageTag: nil, showOnHome: false, includeInCarousel: true),
            V3HomeLibraryPreference(libraryID: "gone", name: "Gone", collectionType: "movies", primaryImageTag: nil, showOnHome: true, includeInCarousel: true),
            V3HomeLibraryPreference(libraryID: "a", name: "Old A", collectionType: "movies", primaryImageTag: nil, showOnHome: true, includeInCarousel: false)
        ]
        let defaultCarousel: (LibraryItem) -> Bool = { ["movies", "tvshows", "mixed", "homevideos"].contains($0.collectionType?.lowercased() ?? "") }

        let reconciled = V3HomeLibraryPreference.reconcile(views: views, saved: saved, hasCustomOrder: false, defaultCarousel: defaultCarousel)
        XCTAssertEqual(reconciled.map(\.libraryID), ["a", "b", "c", "d"])
        XCTAssertEqual(reconciled[0].name, "a"); XCTAssertTrue(reconciled[0].showOnHome); XCTAssertFalse(reconciled[0].includeInCarousel)
        XCTAssertTrue(reconciled[1].showOnHome); XCTAssertFalse(reconciled[1].includeInCarousel)
        XCTAssertEqual(reconciled[2].name, "c"); XCTAssertFalse(reconciled[2].showOnHome); XCTAssertTrue(reconciled[2].includeInCarousel)
        XCTAssertTrue(reconciled[3].showOnHome); XCTAssertTrue(reconciled[3].includeInCarousel)

        let reorderedViews = [views[3], views[2], views[0], views[1]]
        let followed = V3HomeLibraryPreference.reconcile(views: reorderedViews, saved: reconciled, hasCustomOrder: false, defaultCarousel: defaultCarousel)
        XCTAssertEqual(followed.map(\.libraryID), ["d", "c", "a", "b"])
        XCTAssertFalse(followed[1].showOnHome); XCTAssertFalse(followed[2].includeInCarousel)
    }

    func testLibraryPreferenceReconciliationInsertsNewLibrariesRelativelyWithCustomOrder() {
        let defaultCarousel: (LibraryItem) -> Bool = { _ in true }
        let views = [
            item("a", type: "CollectionFolder", collectionType: "movies"),
            item("b", type: "CollectionFolder", collectionType: "movies"),
            item("c", type: "CollectionFolder", collectionType: "tvshows"),
            item("d", type: "CollectionFolder", collectionType: "mixed")
        ]
        let saved = [
            V3HomeLibraryPreference(libraryID: "c", name: "c", collectionType: "tvshows", primaryImageTag: nil, showOnHome: false, includeInCarousel: true),
            V3HomeLibraryPreference(libraryID: "a", name: "a", collectionType: "movies", primaryImageTag: nil, showOnHome: true, includeInCarousel: false)
        ]
        let inserted = V3HomeLibraryPreference.reconcile(views: views, saved: saved, hasCustomOrder: true, defaultCarousel: defaultCarousel)
        XCTAssertEqual(inserted.map(\.libraryID), ["c", "d", "a", "b"])
        XCTAssertFalse(inserted[0].showOnHome); XCTAssertFalse(inserted[2].includeInCarousel)

        let frontViews = [
            item("x", type: "CollectionFolder", collectionType: "movies"),
            item("y", type: "CollectionFolder", collectionType: "movies"),
            item("a", type: "CollectionFolder", collectionType: "movies"),
            item("b", type: "CollectionFolder", collectionType: "movies")
        ]
        let frontSaved = [
            V3HomeLibraryPreference(libraryID: "b", name: "b", collectionType: "movies", primaryImageTag: nil, showOnHome: true, includeInCarousel: true),
            V3HomeLibraryPreference(libraryID: "a", name: "a", collectionType: "movies", primaryImageTag: nil, showOnHome: true, includeInCarousel: true)
        ]
        let frontInserted = V3HomeLibraryPreference.reconcile(views: frontViews, saved: frontSaved, hasCustomOrder: true, defaultCarousel: defaultCarousel)
        XCTAssertEqual(frontInserted.map(\.libraryID), ["b", "x", "y", "a"])

        let allReplaced = V3HomeLibraryPreference.reconcile(
            views: [item("n1", type: "CollectionFolder"), item("n2", type: "CollectionFolder")],
            saved: [V3HomeLibraryPreference(libraryID: "old", name: "old", collectionType: nil, primaryImageTag: nil, showOnHome: true, includeInCarousel: false)],
            hasCustomOrder: true,
            defaultCarousel: defaultCarousel
        )
        XCTAssertEqual(allReplaced.map(\.libraryID), ["n1", "n2"])
    }

    func testMediaManagementOverlayListClearsDockAndBottomInset() {
        let bottomInset: CGFloat = 34
        let preferences = (0..<18).map {
            V3HomeLibraryPreference(libraryID: "lib-\($0)", name: "媒体库 \($0)", collectionType: "movies", primaryImageTag: nil, showOnHome: true, includeInCarousel: true)
        }
        var range = 0.30
        let root = ServerDockHost(bottomInset: bottomInset, dock: Color.clear.frame(height: ServerDockMetrics.height)) {
            V3MediaManagementOverlayView(
                preferences: preferences,
                carouselEnabled: true,
                carouselDisplayRange: Binding(get: { range }, set: { range = $0 }),
                onClose: {},
                onPreferencesChanged: { _, _ in },
                onRangeCommit: { _ in }
            )
            .environment(\.serverDockBottomInset, bottomInset)
        }
        let host = UIHostingController(rootView: root)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 800))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        host.view.layoutIfNeeded()

        func findScrollView(in view: UIView) -> UIScrollView? {
            if let scrollView = view as? UIScrollView { return scrollView }
            for subview in view.subviews {
                if let found = findScrollView(in: subview) { return found }
            }
            return nil
        }
        let scrollView = findScrollView(in: host.view)
        XCTAssertNotNil(scrollView)
        let expected = ServerDockMetrics.contentBottomPadding(bottomInset: bottomInset)
        XCTAssertGreaterThanOrEqual(scrollView?.adjustedContentInset.bottom ?? 0, expected - 1)
        window.isHidden = true
    }
}
