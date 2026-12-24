import ListEngineChumbulev
import SwiftUI

/// Main screen: blocks from the arrangement's layout (`layouts/today-*.layout.json`), refreshed every
/// minute so "now" and chains move. The pool and the timeline both pull to refresh (full sync).
/// Top left: Lists with the problems badge; top right: search, in the system navigation bar with the day's name
/// centred as its title (so the bar's buttons flow into a pushed page's, as on the other tabs). In landscape the same buttons stand in a column along the physical top, each where it is upright on the
/// physical screen (see `PhysicalBottom`); the layout is the landscape one from settings. The arrows next to the day's name
/// slide the pool and the timeline together to yesterday / tomorrow (and further): another day shows its own
/// events, reminders, dated tasks and habits; its name, or the Today tab, brings back today. With the paged
/// arrangement a swipe turns between the pool and the timeline pages. Left of the pool the backlog pages (Soon, then
/// Half year, then Someday) open one by one when the first page is pulled right past its edge (`TasksStrip`); a swipe
/// moves freely between the opened pages, a backlog page has its list's title in the bar, and another tab forgets them.
/// Tasks, and the tab bar's "+", are dragged between all these pages (see `TaskDragState`, owned by `RootView`).
struct TodayScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.tokens) private var tokens
    @Environment(\.rules) private var rules
    @Environment(\.openURL) private var openURL
    @Environment(\.physicalBottom) private var physicalBottom
    @State private var pendingAction: PendingAction?
    @State private var width: CGFloat = 0
    @State private var screenFrame = CGRect.zero
    @State private var portraitCarryEdgeWidth: CGFloat?
    @State private var pager = TodayPager()
    @Environment(TaskDragState.self) private var taskDrag
    /// Rows the list engine carries across the pages and onto the timeline.
    @State private var carry = TasksCarry()
    /// Where the bar's buttons stand upright (`DayBarRoom`).
    @State private var barButtons: [TodayButtons.Item: CGRect] = [:]
    @State private var isKeyboardShown = false
    @State private var safeArea = EdgeInsets()

    private var isLandscape: Bool { physicalBottom != nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                if physicalBottom == .trailing { landscapeColumn(bottom: .trailing) }
                content
                if physicalBottom == .leading { landscapeColumn(bottom: .leading) }
            }
        }
        .screenBackground()
        .background {
            Color.clear
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { screenFrame = $0 }
                .ignoresSafeArea(.container)
        }
        .onChange(of: leadingButtonDistance) { _, distance in
            if let distance { portraitCarryEdgeWidth = distance }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeArea = $0 }
        // Upright, the system bar; lying sideways the buttons stand in their own column along the physical top.
        .toolbar(isLandscape ? .hidden : .visible, for: .navigationBar)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isLandscape {
                ToolbarItemGroup(placement: .topBarLeading) {
                    TodayButtons(placement: .leading, onFrame: barButtonMoved)
                }
                ToolbarItem(placement: .principal) {
                    uprightTitle
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    TodayButtons(placement: .trailing, onFrame: barButtonMoved)
                }
            }
        }
        .searchOnTitleHold { router.open(.search(.tasksAndEvents)) }
        .actionConfirmation($pendingAction) { handler.run($0.action, taskName: $0.taskName) }
        // A drag asks for a page; the pages shown now turn to it.
        .onChange(of: taskDrag.turnRequest) { _, page in
            guard let page else { return }
            if let index = TasksPageStrip.index(of: page, in: pages) { turn(to: index) }
            taskDrag.turnHandled()
        }
        .onAppear {
            carry.follow(model: model, drag: taskDrag, day: { [model, pager] in model.plan(at: model.clock.now, dayOffset: pager.dayOffset) },
                         cooldownSeconds: rules.gestures.pageEdgeCooldownSeconds, turn: turnForCarry)
        }
        .environment(carry)
        // Only lying sideways (`tabBarRoom`): upright, Today would redraw whenever a page over it shows or hides the keyboard.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            if isLandscape, !isKeyboardShown { isKeyboardShown = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            if isKeyboardShown { isKeyboardShown = false }
        }
        .onChange(of: router.tasksTaps) { showTodaysPool(forgetsBacklog: true) }
        // Another tab forgets the backlog pages.
        .onChange(of: router.tab) { _, tab in
            if tab != .today { pager.closeBacklog(poolBlock: poolBlock) }
        }
    }

    /// Upright, Today is pages (the pool, the timeline, the lists left of the pool); turned sideways, the pool on the left
    /// and the timeline on the right, half the screen each; a list opened left of the pool takes the left half (D-191).
    private var arrangement: AppSettings.TodayArrangement {
        isLandscape ? .sideBySide : .paged
    }

    private func barButtonMoved(_ item: TodayButtons.Item, to frame: CGRect?) {
        if barButtons[item] != frame { barButtons[item] = frame }
    }

    private var leadingButtonDistance: CGFloat? {
        guard !isLandscape, let frame = barButtons[.lists], screenFrame.width > 0,
              frame.midX > screenFrame.minX, frame.midX < screenFrame.midX else { return nil }
        return frame.midX - screenFrame.minX
    }

    private var carryEdgeInsets: CarryEdgeInsets? {
        guard screenFrame.width > 0 else { return nil }
        // Landscape uses the portrait measurement when available, or the bar metrics before the first measurement.
        let barCenter = tokens.bar(.barSideInset) + tokens.bar(.barButton) / 2
        let width = leadingButtonDistance ?? portraitCarryEdgeWidth ?? barCenter
        return CarryEdgeInsets(screen: screenFrame, width: min(width, screenFrame.width / 2))
    }

    @ViewBuilder private var uprightTitle: some View {
        if let room = dayBarRoom {
            GeometryReader { geometry in
                let bounds = geometry.frame(in: .global)
                let center = screenFrame.midX
                title
                    .frame(width: DayBarRoom.centeredTitleWidth(in: bounds, center: center))
                    .position(x: center - bounds.minX, y: geometry.size.height / 2)
            }
            .frame(width: room, height: tokens.size(.dayArrowTarget))
        } else {
            title
        }
    }

    private var dayBarRoom: CGFloat? {
        guard screenFrame.width > 0 else { return nil }
        let frames = { (placement: TodayButtons.Placement) in placement.items.compactMap { barButtons[$0] } }
        return DayBarRoom.width(leading: frames(.leading), trailing: frames(.trailing), gap: tokens.bar(.barButtonPadding),
                                center: screenFrame.midX)
    }

    private var layout: ScreenLayout { model.config.todayLayout(for: arrangement, landscape: isLandscape) }
    private var pages: [TasksPage] {
        TasksPageStrip.pages(layout: layout, opened: pager.openedBacklog, backlog: model.backlogLists)
    }
    /// On halves the last page is never the one shown first (it stands on the right of the one before it).
    private var pageCount: Int { layout.isHalves ? max(pages.count - 1, 1) : pages.count }
    /// The pool's place among the day's pages.
    private var poolBlock: Int { TasksPageStrip.homeIndex(layout: layout, opened: 0) }

    /// The day's name: back to today and, on pages, to the pool's page; the Tasks tab also forgets the backlog pages.
    private func showTodaysPool(forgetsBacklog: Bool = false) {
        pager.showPool(poolBlock: poolBlock, forgetsBacklog: forgetsBacklog, animation: tokens.animation)
    }

    /// On a backlog page its list's title, plainly; on the day's pages the day's name with its arrows (`TodayTitle`).
    private var title: some View {
        let shown = pages.indices.contains(pager.page) ? pages[pager.page] : nil
        return TodayTitle(list: shown?.backlogID.flatMap(model.config.lists.backlogList), dayNavigation: dayNavigation,
                          physicalBottom: physicalBottom)
    }

    /// The day the pool shows.
    private var shownDay: LocalDate { model.context().today.adding(days: pager.dayOffset) }
    private var isShowingToday: Bool { pager.dayOffset == 0 }
    /// The lists left of the pool that open with no pull (`AppSettings.Lists.needsPull`).
    private var freeLists: Int { model.settings.lists.needsPull ? 0 : model.backlogLists.count }

    private func turn(to newPage: Int) {
        pager.turn(to: newPage, pageCount: pageCount, animation: tokens.animation)
    }

    private func turnForCarry(to edge: PagedStackEdge) -> Bool {
        let previous = pager.page
        let previouslyReached = pager.reachedBacklog
        switch edge {
        case .unopenedLeadingPage:
            withAnimation(tokens.animation) { pager.openNextBacklog(count: model.backlogLists.count) }
        case .page(let index):
            turn(to: index)
        }
        return pager.page != previous || pager.reachedBacklog != previouslyReached
    }

    /// Lying sideways the pages' container is laid out from the screen's edge at the physical bottom, past the safe area
    /// there: the tab bar's inner side is its edge, and what the strip pushes past it shows through the glass. With the
    /// keyboard up there is no bar.
    private var tabBarRoom: CGFloat { isKeyboardShown ? 0 : tokens.bar(.landscapeTabBarRoom) }

    private var content: some View {
        GeometryReader { geometry in
            let layout = layout
            let bottomInset = geometry.safeAreaInsets.bottom
            let edgeInset = ListTheme.app.rows.sideInset
            GeometryReader { extended in
                let topOverlap = max(0, geometry.frame(in: .global).minY - extended.frame(in: .global).minY)
                let uprightTopInset = isLandscape ? 0 : topOverlap + tokens.space(.headerToPlate)
                TimelineView(.periodic(from: .now, by: model.config.rules.timeline.refreshSeconds)) { _ in
                    let plan = model.plan(at: model.clock.now, dayOffset: pager.dayOffset)
                    let fade = 1 - min(abs(pager.daySlide) / geometry.size.width, 1) * tokens.opacity(.daySwipeFade)
                    TasksStrip(layout: layout, pages: pages, pager: pager, plan: plan, handler: handler, bottomInset: bottomInset,
                               isLandscape: isLandscape, uprightTopInset: uprightTopInset, edgeInset: edgeInset, fade: fade, onTurn: turn,
                               carryEdgeInsets: carryEdgeInsets, onEdgeFrames: { carry.edges = $0 })
                    .padding(.leading, edgeInset + (physicalBottom == .leading ? tabBarRoom : 0))
                    .padding(.trailing, edgeInset + (physicalBottom == .trailing ? tabBarRoom : 0))
                    .padding(.top, isLandscape ? tokens.space(.headerToPlate) : 0)
                    // An empty pool still takes the swipe.
                    .contentShape(Rectangle())
                    // A lifted row's shadow fits above the first row; sideways it may reach over the margins and the next block.
                    .environment(\.liftRoom, LiftRoom(top: tokens.space(.liftShadow), sides: tokens.size(.liftOverhang)))
                }
            }
            // Turned, everything is laid out anew: nothing measured on the other side stays.
            .id(isLandscape)
            .ignoresSafeArea(.container, edges: isLandscape ? .bottom : [.top, .bottom])
            .background { daySwipe(width: geometry.size.width) }
            .onChange(of: arrangement) { pager.resetPage() }
            .onChange(of: freeLists, initial: true) { _, count in pager.setFreeLists(count) }
        }
        .ignoresSafeArea(.container, edges: physicalBottom == .leading ? .leading : physicalBottom == .trailing ? .trailing : [])
    }

    /// A horizontal drag moves the pages with the finger and, far enough, turns the page; at the first page it pulls the
    /// next backlog page open (`TodayPager`).
    private func daySwipe(width: CGFloat) -> TasksPagePan {
        TasksPagePan(axisRatio: rules.gestures.daySwipeAxisRatio, canBegin: {
            router.tab == .today && router.takesNewItemOnTasks && !router.isProblemsPresented
                && taskDrag.item == nil && taskDrag.section == nil && taskDrag.newItemPoint == nil
        }, onChange: { offset in
            // UIKit can begin with zero translation. Wait for movement before updating the pager's axis.
            guard offset != 0 || pager.isSwipingSideways else { return }
            let armed = pager.swipeChanged(CGSize(width: offset, height: 0), containerWidth: width, pageCount: pageCount,
                                           backlogCount: model.backlogLists.count, gestures: rules.gestures)
            if armed { Haptics.play(.pullArmed) }
        }, onEnd: { offset, projected, speed in
            pager.swipeEnded(CGSize(width: offset, height: 0), predicted: CGSize(width: projected, height: 0),
                             velocity: CGSize(width: speed, height: 0), containerWidth: width, pageCount: pageCount,
                             backlogCount: model.backlogLists.count, gestures: rules.gestures, duration: tokens.duration(.animation))
        }, onCancel: pager.endSwipe)
    }

    /// The arrows around the shown day's name; on another day, tapping the name goes back to today.
    private var dayNavigation: DayNavigation {
        DayNavigation(dayOffset: pager.dayOffset, onStep: { pager.changeDay(by: $0, width: width, duration: tokens.duration(.animation)) }) {
            showTodaysPool()
        }
    }

    /// The phone lying sideways: the bar's buttons in a column along the physical top, each where it is on the
    /// physical screen upright (the right end of the bar at the physical right, the arrows pointing the same way). Its
    /// container is the screen's height less `barSideInset` at both ends, whatever the safe area takes from it; the first
    /// and the last group stand at its ends and the day's name in its middle, so nothing can push them past the screen.
    private func landscapeColumn(bottom: HorizontalEdge) -> some View {
        let slots = PhysicalBottom.physicalOrder(LandscapeSlot.allCases, bottom: bottom).filter { $0 != .day }
        return VStack(spacing: 0) {
            if let first = slots.first { landscapeButtons(first, bottom: bottom) }
            Spacer(minLength: 0)
            if let last = slots.last { landscapeButtons(last, bottom: bottom) }
        }
        .frame(maxHeight: .infinity)
        .overlay { title }
        .padding(.top, tokens.bar(.barSideInset) - safeArea.top)
        .padding(.bottom, tokens.bar(.barSideInset) - safeArea.bottom)
        // Their glass casts a shadow over the blocks beside them.
        .zIndex(LiftLayer.beside(blocks: layout.blocks.count))
    }

    private func landscapeButtons(_ slot: LandscapeSlot, bottom: HorizontalEdge) -> some View {
        BarButtonGroup(axis: .vertical) {
            TodayButtons(placement: slot == .leading ? .leading : .trailing, bottom: bottom)
        }
    }

    /// The bar upright, from the physical left to the physical right.
    private enum LandscapeSlot: CaseIterable { case leading, day, trailing }

    private var handler: TaskActionHandler {
        var handler = TaskActionHandler(model: model, router: router, openURL: openURL) { pendingAction = $0 }
        handler.shownDay = shownDay
        return handler
    }
}
