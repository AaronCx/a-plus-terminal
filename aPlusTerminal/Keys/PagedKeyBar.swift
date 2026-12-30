import SwiftUI

/// A key bar's rows: the fixed keys, and above them (or beside them, where
/// there is room for one row) the strip that pages through the others, with
/// its dots. It draws whatever layout it is given. What a key does and how it
/// is lit is `keyView`'s, so it knows neither the Monitor nor the terminal.
struct PagedKeyBar<Key: BarKey, KeyView: View>: View {
    let fixed: [Key]
    /// The strip's keys. Every group starts a page.
    let groups: [[Key]]
    let layout: KeyBarLayout
    /// The page of the strip the user is on: where the last scroll of
    /// theirs ended. The owner may send them to another one.
    @Binding var place: Int
    /// The accessibility identifier of the dots.
    let pageIdentifier: String
    @ViewBuilder let keyView: (Key) -> KeyView

    /// The page that is in view, as the strip itself measures it: the dots.
    @State private var shownPage = 0
    /// The user's scroll is under way.
    @State private var scrolling = false

    var body: some View {
        let pages = layout.pages(of: groups)
        Group {
            if layout.rows == 2 {
                // The paged strip on top, the fixed keys next to the keyboard.
                VStack(spacing: 0) {
                    pageDots(count: pages.count)
                        .padding(.top, 2)
                    strip(pages)
                        .padding(.horizontal, KeyBarLayout.gridInset)
                    fixedRow
                        .padding(.horizontal, KeyBarLayout.gridInset)
                        .padding(.top, 4)
                        .padding(.bottom, 5)
                }
            } else if pages.isEmpty {
                // Nothing to page through: the fixed keys alone.
                fixedRow
                    .padding(.horizontal, KeyBarLayout.gridInset)
            } else {
                HStack(spacing: 0) {
                    fixedRow
                        .frame(width: CGFloat(KeyBarLayout.fixedKeys) * KeyBarLayout.minimumPitch)
                        .padding(.top, 5 + KeyBarLayout.dotsHeight)
                        .padding(.bottom, 2)
                    // A hairline between the keys that stay and the strip.
                    Color(.separator)
                        .frame(width: 0.5, height: 24)
                        .padding(.top, 5 + KeyBarLayout.dotsHeight)
                        .accessibilityHidden(true)
                    VStack(spacing: 0) {
                        pageDots(count: pages.count)
                            .padding(.top, 5)
                        strip(pages)
                            .padding(.bottom, 2)
                    }
                }
            }
        }
        .frame(height: layout.height)
        .onChange(of: layout) { old, new in
            // A rotation: pages of another width. The user stays with the
            // keys they were looking at (`strip` goes there).
            place = new.page(showing: place, of: old, in: groups)
        }
    }

    private var fixedRow: some View {
        HStack(spacing: 0) {
            ForEach(fixed) { key in
                keyView(key)
            }
        }
        .frame(height: KeyBarLayout.rowHeight)
    }

    /// The paged strip: one page per group while a page holds ten keys, more
    /// when it holds fewer. A page that is not full keeps the grid.
    ///
    /// The strip is another scroll view in portrait than in landscape, and a
    /// new one starts at its first page, whatever it is told before it has a
    /// size. So it goes to `place` whenever its own geometry says that it
    /// shows another page and the user is not the one who is scrolling.
    private func strip(_ pages: [[Key]]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, keys in
                        HStack(spacing: 0) {
                            ForEach(keys) { key in
                                keyView(key)
                            }
                            ForEach(keys.count..<max(keys.count, layout.pageColumns), id: \.self) { _ in
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                        .containerRelativeFrame(.horizontal)
                        .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, phase, context in
                // A new scroll view says once that it is idle, before
                // anybody has scrolled it.
                let ended = scrolling && phase == .idle
                scrolling = phase != .idle
                if ended { place = Self.page(in: context.geometry) }
            }
            .onScrollGeometryChange(for: StripView.self) { geometry in
                StripView(width: geometry.containerSize.width, contentWidth: geometry.contentSize.width,
                          page: Self.page(in: geometry))
            } action: { _, now in
                shownPage = now.page
                if !scrolling, now.page != place { proxy.scrollTo(place, anchor: .leading) }
            }
            .onChange(of: place) {
                if !scrolling, shownPage != place { proxy.scrollTo(place, anchor: .leading) }
            }
        }
        .frame(height: KeyBarLayout.rowHeight)
        // On a phone held sideways the strip ends at the safe area, and there
        // a scroll view runs on to the edge of the screen. The keys of the
        // next page would stand beside this page, and take touches.
        .clipped()
        .contentShape(Rectangle())
    }

    /// What of the strip's geometry can move it to another page.
    private struct StripView: Equatable {
        var width: CGFloat
        var contentWidth: CGFloat
        var page: Int
    }

    private static func page(in geometry: ScrollGeometry) -> Int {
        guard geometry.containerSize.width > 0 else { return 0 }
        return max(0, Int((geometry.contentOffset.x / geometry.containerSize.width).rounded()))
    }

    private func pageDots(count: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(Color.primary.opacity(index == shownPage ? 0.8 : 0.25))
                    .frame(width: 4, height: 4)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: KeyBarLayout.dotsHeight)
        // Said as a page control is.
        .accessibilityElement()
        .accessibilityIdentifier(pageIdentifier)
        .accessibilityLabel("Key Page")
        .accessibilityValue("\(shownPage + 1) of \(count)")
    }
}
