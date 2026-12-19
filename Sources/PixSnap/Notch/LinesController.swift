import AppKit
import PixSnapCore

/// The clotheslines on screen with the search box above them and the pager below: which ropes are
/// up, sliding them down and away, paging to older ones and narrowing them to a search.
@MainActor
final class LinesController {
    /// What to hang: the days, what to say when there are none, and while searching, how many
    /// captures matched.
    struct Lines {
        let days: [HistoryGrouping.Day]
        let emptyMessage: String
        let found: Int?
    }

    /// Supplies the days to hang, for what's being searched for, each time the lines are about to change.
    var loadDays: ((String) -> Lines)?

    let clothesline: ClotheslineView
    let search = SearchBox()
    let pager = PagerView()

    private let screenFrame: CGRect
    /// How far down the lines start: below the notch (or the menu bar on other screens) and the
    /// search box.
    private let topInset: CGFloat
    /// Settled, and taking keys and scrolling.
    private var isOut = false
    private var query = ""
    private var searchWork: DispatchWorkItem?
    /// Every rope there is to hang, newest first, and the first one on screen.
    private var ropes: [ClotheslineLayout.Rope] = []
    private var ropeOffset = 0
    private var scrolled: CGFloat = 0
    private var lastPage = Date.distantPast

    /// The whole window, which the views have been added to.
    private var bounds: CGRect { clothesline.superview?.bounds ?? .zero }

    /// `topEdge` is how much the notch or the menu bar takes at the top of the screen.
    init(screenFrame: CGRect, below topEdge: CGFloat) {
        self.screenFrame = screenFrame
        topInset = topEdge + 6 + SearchBox.band
        clothesline = ClotheslineView(frame: CGRect(x: 0, y: 0, width: screenFrame.width, height: ClotheslineView.Plan.empty.height))
        clothesline.isHidden = true
        search.isHidden = true
        search.onChange = { [weak self] text in self?.searchChanged(text) }
        pager.isHidden = true
        pager.onPage = { [weak self] step in self?.page(by: step) }
    }

    // MARK: Hanging

    /// Loads the newest captures onto the lines, not searching. The window covers the screen by now.
    func prepare() {
        query = ""
        search.reset()
        ropeOffset = 0
        pager.isHidden = true
        let (plan, lines) = planLines()
        clothesline.frame = CGRect(x: 0, y: 0, width: bounds.width, height: plan.height)
        hang(plan, emptyMessage: lines.emptyMessage)
        // The search box sits centered under the notch, above the lines.
        search.frame = CGRect(x: (bounds.width - SearchBox.size.width) / 2, y: bounds.height - topInset + (SearchBox.band - SearchBox.size.height) / 2,
                              width: SearchBox.size.width, height: SearchBox.size.height)
    }

    /// Rebuilds the lines in place after captures come back from the basket; `dropping` falls in
    /// with a bounce, or all of them when nil.
    func reload(dropping entry: HistoryEntry?, animated: Bool = true) {
        let (plan, lines) = planLines()
        clothesline.frame = CGRect(x: 0, y: bounds.height - topInset - plan.height, width: bounds.width, height: plan.height)
        hang(plan, emptyMessage: lines.emptyMessage)
        search.found = lines.found
        updatePager()
        if animated { clothesline.playDropAnimation(only: entry) }
    }

    /// The lines get the screen below the notch, minus room for the basket at the bottom.
    private func planLines() -> (ClotheslineView.Plan, Lines) {
        let lines = loadDays?(query) ?? Lines(days: [], emptyMessage: "", found: nil)
        let visible = NSScreen.screens.first { $0.frame == screenFrame }?.visibleFrame ?? screenFrame
        let available = visible.maxY - topInset - visible.minY - BasketView.size.height - 40 - PagerView.band
        ropes = ClotheslineView.ropes(lines.days, width: screenFrame.width, availableHeight: available)
        ropeOffset = min(ropeOffset, max(0, ropes.count - ClotheslineView.ropesOnScreen))
        let shown = Array(ropes.dropFirst(ropeOffset).prefix(ClotheslineView.ropesOnScreen))
        return (ClotheslineView.plan(shown, width: screenFrame.width, availableHeight: available), lines)
    }

    private func hang(_ plan: ClotheslineView.Plan, emptyMessage: String) {
        clothesline.show(plan, style: AppSettings.shared.ropeStyle,
                         image: { HistoryLibrary.shared.image(for: $0, pixelSize: $1) },
                         moving: { HistoryLibrary.shared.movingThumbnail(for: $0) }, emptyMessage: emptyMessage)
    }

    // MARK: Coming down and going away

    /// 0: the lines are tucked above the top of the screen; 1: hanging in place under the notch.
    private func place(progress: CGFloat) {
        let tucked = bounds.height
        clothesline.setFrameOrigin(CGPoint(x: 0, y: tucked + (settledY - tucked) * progress))
        clothesline.alphaValue = min(1, progress * 1.6)
    }

    private var settledY: CGFloat { bounds.height - topInset - clothesline.frame.height }

    /// Follows the mouse pulling them down.
    func pull(to distance: CGFloat) {
        clothesline.isHidden = false
        place(progress: min(1, max(0, distance / max(clothesline.frame.height, 1))))
    }

    /// Settles the lines into place, and brings out the search box and the pager.
    func comeDown() {
        isOut = true
        clothesline.isHidden = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.45
            context.timingFunction = Motion.settle
            clothesline.animator().setFrameOrigin(CGPoint(x: 0, y: settledY))
            clothesline.animator().alphaValue = 1
        }
        clothesline.playDropAnimation()
        search.isHidden = false
        search.alphaValue = 0
        updatePager()
        pager.alphaValue = 0
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.25
            search.animator().alphaValue = 1
            pager.animator().alphaValue = 1
        }
    }

    /// Pulls the lines up off the screen.
    func goAway(completion: @escaping @MainActor @Sendable () -> Void) {
        cancel()
        search.isHidden = true
        pager.isHidden = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            clothesline.animator().setFrameOrigin(CGPoint(x: 0, y: bounds.height))
            clothesline.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.clothesline.isHidden = true
                completion()
            }
        })
    }

    /// Stops answering, and drops a search about to happen.
    func cancel() {
        isOut = false
        searchWork?.cancel()
    }

    // MARK: Older ropes

    /// Moves `step` ropes toward older (positive) or newer captures; the new ones slide in.
    func page(by step: Int) {
        guard isOut else { return }
        let target = min(max(ropeOffset + step, 0), max(0, ropes.count - ClotheslineView.ropesOnScreen))
        guard target != ropeOffset else { return }
        ropeOffset = target
        reload(dropping: nil, animated: false)
        let settled = clothesline.frame.origin
        clothesline.setFrameOrigin(CGPoint(x: settled.x, y: settled.y + (step > 0 ? -50 : 50)))
        clothesline.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = Motion.settle
            clothesline.animator().setFrameOrigin(settled)
            clothesline.animator().alphaValue = 1
        }
    }

    /// Scrolling down (or swiping up) shows older ropes, a rope per flick.
    func scroll(with event: NSEvent) {
        // A flick's coasting would run through the whole history.
        guard event.momentumPhase.isEmpty else { return }
        if event.phase == .began { scrolled = 0 }
        scrolled += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 60
        guard abs(scrolled) >= 50, Date().timeIntervalSince(lastPage) > 0.22 else { return }
        page(by: scrolled < 0 ? 1 : -1)
        scrolled = 0
        lastPage = Date()
    }

    /// Under the lines when there are more ropes than fit: how many older captures are left.
    private func updatePager() {
        guard isOut, ropes.count > ClotheslineView.ropesOnScreen else {
            pager.isHidden = true
            return
        }
        let older = ropes.dropFirst(ropeOffset + ClotheslineView.ropesOnScreen).reduce(0) { $0 + $1.entries.count }
        pager.update(older: older, canGoNewer: ropeOffset > 0)
        let size = pager.fittingSize
        pager.frame = CGRect(x: ((bounds.width - size.width) / 2).rounded(),
                             y: settledY - PagerView.band + (PagerView.band - size.height) / 2,
                             width: size.width, height: size.height)
        pager.isHidden = false
    }

    // MARK: Search

    /// Searches as if `text` had been typed.
    func search(for text: String) {
        search.type(text)
        searchChanged(text)
    }

    /// The lines follow what's typed, a moment after typing stops.
    private func searchChanged(_ text: String) {
        searchWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, isOut, text != query else { return }
            query = text
            ropeOffset = 0
            reload(dropping: nil, animated: false)
            // The photos still fade in, so the change reads as a new set.
            clothesline.alphaValue = 0
            NSAnimationContext.runAnimationGroup { $0.duration = 0.18; self.clothesline.animator().alphaValue = 1 }
        }
        searchWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }
}
