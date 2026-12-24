import SwiftUI

/// Where Tasks stands: the page of its strip (`TasksPageStrip`) and how far a finger has moved it, the backlog pages
/// opened left of the pool and how far the first page is pulled to open the next one, the day shown and how far it has
/// slid out. The screen draws from it; the swipe, the page edge, a dragged task, the arrows and the Tasks tab move it.
@MainActor
@Observable
final class TodayPager {
    /// The page of the strip shown.
    private(set) var page = 0
    /// How far a sideways drag has moved the pages with the finger.
    private(set) var pageDrag: CGFloat = 0
    /// How many backlog pages stand left of the pool: none, or all of them once the pull opened the first (a list shown
    /// keeps its neighbours in sight).
    private(set) var openedBacklog = 0
    /// How many of them a swipe can reach, nearest first: the next one opens only by a pull past the last reached.
    private(set) var reachedBacklog = 0
    /// How many lists are open from the start, with no pull (`AppSettings.Lists.needsPull` off: all of them).
    private(set) var freeLists = 0
    /// How far the first page is pulled right to open the next backlog page (the finger's way, resisted).
    private(set) var sidePull: CGFloat = 0
    private var arming = PullArming()
    private var pageTransition: UUID?
    var isPageStationary: Bool { pageDrag == 0 && sidePull == 0 && pageTransition == nil }
    /// The pull has gone far enough: letting go opens the next backlog page.
    var isPullArmed: Bool { arming.isArmed }
    /// The day shown: 0 today, 1 tomorrow, -1 yesterday.
    private(set) var dayOffset = 0
    /// How far the shown day has slid out to the side while the arrows change it.
    private(set) var daySlide: CGFloat = 0
    /// The direction of the drag in progress, decided by its first movement.
    private var swipeAxis: TodaySwipe.Axis?
    /// A drag going sideways is in progress: while it lasts only the pages move, the lists on them do not scroll.
    var isSwipingSideways: Bool { swipeAxis == .horizontal }

    /// Turns to a page of `pageCount` (1 without pages: nothing to turn to).
    func turn(to newPage: Int, pageCount: Int, animation: Animation) {
        guard newPage != page, (0..<pageCount).contains(newPage) else { return }
        animatePages(animation) {
            page = newPage
            pageDrag = 0
            // A list reached otherwise (its edge tapped, a task dragged there) is reached.
            if newPage < openedBacklog { reachedBacklog = max(reachedBacklog, openedBacklog - newPage) }
        }
    }

    /// Another arrangement starts at its first page, without the backlog pages.
    func resetPage() {
        closeBacklog()
    }

    /// The lists open with no pull: all `count` of them, or none (each opens with a pull). What is shown stays shown.
    func setFreeLists(_ count: Int) {
        guard count != freeLists else { return }
        freeLists = count
        let opened = max(openedBacklog, count)
        page += opened - openedBacklog
        openedBacklog = opened
        reachedBacklog = max(count, count == 0 ? 0 : reachedBacklog)
        if count == 0 { closeBacklog(poolBlock: max(page - openedBacklog, 0)) }
    }

    /// The backlog pages are forgotten (another tab was opened): Tasks shows the pool's page, `poolBlock` of the day's
    /// pages; lists open with no pull stay open.
    func closeBacklog(poolBlock: Int = 0) {
        openedBacklog = freeLists
        reachedBacklog = freeLists
        page = freeLists + poolBlock
        pageDrag = 0
        sidePull = 0
        arming = PullArming()
    }

    /// The leftmost page a swipe can turn to.
    private var firstReachedPage: Int { max(openedBacklog - reachedBacklog, 0) }

    /// A rightward drag here pulls the next backlog page open instead of turning.
    func canPullOpen(backlogCount: Int) -> Bool {
        page == firstReachedPage && reachedBacklog < backlogCount
    }

    /// The same next list opens on a pull or when a carried row reaches that edge.
    func openNextBacklog(count: Int) {
        guard canPullOpen(backlogCount: count) else { return }
        openedBacklog = count
        reachedBacklog += 1
        page = count - reachedBacklog
    }

    /// On pages a sideways drag moves them with the finger, all the way until it lifts; past the last page it does
    /// nothing, and at the leftmost one reached a rightward drag pulls it to open the next of `backlogCount` backlog pages
    /// (the day changes with the arrows). True when the pull has just armed: the moment to feel.
    @discardableResult
    func swipeChanged(_ translation: CGSize, containerWidth: CGFloat, pageCount: Int, backlogCount: Int = 0,
                      gestures: RulesConfig.Gestures) -> Bool {
        let axis = TodaySwipe.axis(locked: swipeAxis, width: translation.width, height: translation.height,
                                   axisRatio: gestures.daySwipeAxisRatio)
        swipeAxis = axis
        guard axis == .horizontal else { return false }
        if translation.width > 0, canPullOpen(backlogCount: backlogCount) {
            pageDrag = 0
            sidePull = PullArming.stretch(translation.width, dimension: containerWidth, resistance: gestures.pullResistance)
            return arming.update(pull: sidePull, threshold: gestures.sidePullThreshold)
        }
        if sidePull != 0 {
            sidePull = 0
            _ = arming.update(pull: 0, threshold: gestures.sidePullThreshold)
        }
        guard TodaySwipe.page(forward: translation.width < 0, page: page, pageCount: pageCount) != nil else { return false }
        pageDrag = translation.width
        return false
    }

    /// The finger is gone without the swipe ending (the system took the touch away): the pages go back to rest. After a
    /// swipe that ended there is nothing left to do.
    func endSwipe() {
        guard swipeAxis != nil else { return }
        cancelSwipe()
    }

    /// The drag is not a swipe after all (a task is being dragged): the pages stay where they are.
    func cancelSwipe() {
        swipeAxis = nil
        _ = arming.release()
        guard pageDrag != 0 || sidePull != 0 else { return }
        pageDrag = 0
        sidePull = 0
    }

    /// Once the finger lifts: a pull that armed opens the next backlog page and shows it (true then);
    /// past `daySwipeShare` of the width or flung far enough, the page turns at the finger's speed; otherwise the pages go
    /// back.
    @discardableResult
    func swipeEnded(_ translation: CGSize, predicted: CGSize, velocity: CGSize = .zero, containerWidth: CGFloat, pageCount: Int,
                    backlogCount: Int = 0, gestures: RulesConfig.Gestures, duration: Double) -> Bool {
        let axis = TodaySwipe.axis(locked: swipeAxis, width: translation.width, height: translation.height,
                                   axisRatio: gestures.daySwipeAxisRatio)
        swipeAxis = nil
        if sidePull > 0 {
            let opens = arming.release() && canPullOpen(backlogCount: backlogCount)
            animatePages(.interpolatingSpring(duration: duration, bounce: 0)) {
                if opens {
                    // All the lists stand left of the pool from the first pull on; this one is now within a swipe.
                    openNextBacklog(count: backlogCount)
                }
                sidePull = 0
            }
            return opens
        }
        _ = arming.release()
        let isSwipe = TodaySwipe.isSwipe(axis: axis, width: translation.width, predictedWidth: predicted.width,
                                         containerWidth: containerWidth, gestures: gestures)
        if isSwipe, let target = TodaySwipe.page(forward: translation.width < 0, page: page, pageCount: pageCount) {
            finish(to: target, speed: velocity.width, containerWidth: containerWidth, duration: duration)
        } else if pageDrag != 0 {
            animatePages(.easeInOut(duration: duration)) { pageDrag = 0 }
        }
        return false
    }

    /// The rest of the way to the page, starting at the finger's speed and slowing down to rest, as a scroll view's page does.
    private func finish(to target: Int, speed: CGFloat, containerWidth: CGFloat, duration: Double) {
        let remaining = max(Double(containerWidth - abs(pageDrag)), 0)
        let velocity = TodaySwipe.initialVelocity(speed: Double(speed), remaining: remaining)
        animatePages(.interpolatingSpring(duration: duration, bounce: 0, initialVelocity: velocity)) {
            page = target
            pageDrag = 0
        }
    }

    func animatePages(_ animation: Animation, _ update: () -> Void) {
        let transition = UUID()
        pageTransition = transition
        withAnimation(animation, completionCriteria: .removed, update) {
            if self.pageTransition == transition { self.pageTransition = nil }
        }
    }

    /// Yesterday / tomorrow: the day slides out to the side and the other one slides in, each in half of `duration`.
    func changeDay(by step: Int, width: CGFloat, duration: Double) {
        let half = duration / 2
        withAnimation(.easeIn(duration: half)) { daySlide = step > 0 ? -width : width } completion: {
            self.dayOffset += step
            self.daySlide = step > 0 ? width : -width
            withAnimation(.easeOut(duration: half)) { self.daySlide = 0 }
        }
    }

    /// The day's name: today, on the pool's page (`poolBlock` of the day's pages, after the backlog pages open).
    /// The Tasks tab also forgets the backlog pages (`forgetsBacklog`).
    func showPool(poolBlock: Int = 0, forgetsBacklog: Bool = false, animation: Animation) {
        let opened = forgetsBacklog ? freeLists : openedBacklog
        let reached = forgetsBacklog ? freeLists : reachedBacklog
        let home = opened + poolBlock
        guard dayOffset != 0 || page != home || pageDrag != 0 || opened != openedBacklog else { return }
        animatePages(animation) {
            dayOffset = 0
            openedBacklog = opened
            reachedBacklog = reached
            page = home
            pageDrag = 0
            sidePull = 0
        }
    }
}
