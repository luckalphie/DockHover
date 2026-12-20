import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// SwiftUI View 描述“当前状态下应该显示什么”，不是按执行顺序创建控件。
/// @ObservedObject 订阅 Model；@State 只保存悬停、焦点等局部 UI 状态，业务布局统一放在 Model。
struct LauncherView: View {
    @ObservedObject var model: LauncherModel
    @FocusState private var searchFocused: Bool
    @State private var hasAppeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { screen in
            let metrics = GridMetrics(screenSize: screen.size, displayMode: model.gridDisplayMode)
            ZStack {
                desktopBackground(size: screen.size)
                    .onTapGesture { model.dismissRequested?() }
                VStack(spacing: 0) {
                    searchField
                        .frame(width: min(360, metrics.width * 0.65), height: 36)
                        .padding(.top, 20)
                        .padding(.bottom, 30)
                        .accessibilityHidden(model.openFolderID != nil)
                    if model.isLoading {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if model.rootItems.isEmpty {
                        ContentUnavailableView(model.query.isEmpty ? model.text(.noApplications) : model.text(.noResults), systemImage: model.query.isEmpty ? "square.grid.3x3" : "magnifyingglass", description: Text(model.query.isEmpty ? model.text(.restoreHiddenHint) : model.text(.searchHint)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        PagedApplicationGrid(model: model, items: model.rootItems, columns: metrics.columns, rows: metrics.rows, page: model.page, iconSize: metrics.iconSize, animationViewportWidth: metrics.pageViewportWidth, scrollOffset: model.openFolderID == nil ? model.scrollOffset : 0)
                            .padding(.horizontal, GridMetrics.horizontalGridPadding)
                    }
                    PageDots(localizer: model.localizer, count: model.rootPageCount, current: model.page, hidden: model.openFolderID != nil) { model.setPage($0) }
                        .padding(.top, 16)
                        .padding(.bottom, 18)
                }
                .scaleEffect(reduceMotion || model.openFolderID == nil ? 1 : 0.97)
                .blur(radius: reduceMotion || model.openFolderID == nil ? 0 : 3)
                .allowsHitTesting(model.openFolderID == nil)
                .frame(width: metrics.width, height: metrics.height)
                .position(x: screen.size.width / 2, y: screen.size.height / 2)

                if model.rootPageCount > 1 && model.openFolderID == nil {
                    HStack {
                        PageEdge(model: model, direction: -1, enabled: model.page > 0)
                        Spacer()
                        PageEdge(model: model, direction: 1, enabled: model.page < model.rootPageCount - 1)
                    }
                    .frame(width: min(screen.size.width - 12, metrics.width + 72))
                    .position(x: screen.size.width / 2, y: screen.size.height / 2)
                }

                footer.accessibilityHidden(model.openFolderID != nil)

                if let folder = model.openFolder {
                    Color.black.opacity(0.32)
                        .onTapGesture { model.closeFolder() }
                        .onDrop(of: [UTType.launcherItem], delegate: FolderExitDropDelegate(model: model))
                    FolderPanel(model: model, folder: folder, availableSize: screen.size)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.88).combined(with: .opacity))
                }
            }
            // 接近 iPad 主屏幕的落定感：从放大 12% 缩回原尺寸，收起时反向放大淡出。
            // scaleEffect 只改变绘制，不改变网格布局；“减少动态效果”下只保留淡入淡出。
            .scaleEffect(reduceMotion || (model.isPresented && hasAppeared) ? 1 : 1.12)
            .opacity(model.isPresented && hasAppeared ? 1 : 0)
            .animation(.easeOut(duration: reduceMotion ? 0.12 : 0.32), value: model.isPresented && hasAppeared)
            .allowsHitTesting(model.isPresented)
            .onAppear { hasAppeared = true; model.updateGrid(columns: metrics.columns, rows: metrics.rows); searchFocused = true }
            .onChange(of: metrics) { _, value in model.updateGrid(columns: value.columns, rows: value.rows) }
        }
        .environment(\.locale, model.localizer.locale)
        .preferredColorScheme(.dark)
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.87), value: model.openFolderID)
        .onChange(of: model.presentationID) { _, _ in searchFocused = true }
        .onChange(of: model.openFolderID) { _, value in searchFocused = value == nil }
        .alert(model.text(.operationFailed), isPresented: Binding(get: { model.errorText != nil }, set: { if !$0 { model.failure = nil } })) {
            Button(model.text(.okay), role: .cancel) { model.failure = nil }
        } message: { Text(model.errorText ?? "") }
    }

    private func desktopBackground(size: CGSize) -> some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.13, green: 0.19, blue: 0.29), Color(red: 0.12, green: 0.12, blue: 0.22), Color(red: 0.06, green: 0.09, blue: 0.15)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let wallpaper = model.wallpaper {
                Image(nsImage: wallpaper).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 26, opaque: true)
                    .overlay(.black.opacity(0.38))
                    .clipped()
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(.white.opacity(0.65))
            TextField(model.text(.search), text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($searchFocused)
                .accessibilityIdentifier("application-search")
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                    searchFocused = true
                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.6)) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.text(.clearSearch))
            }
        }
        .padding(.horizontal, 13)
        .frame(maxHeight: .infinity)
        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.11), lineWidth: 1))
    }

    private var footer: some View {
        VStack {
            Spacer()
            HStack {
                Button { model.isHelpPresented.toggle() } label: {
                    Label(model.shortcut == .disabled ? model.text(.keyboardControls) : model.shortcutLabel, systemImage: "keyboard")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.48))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $model.isHelpPresented) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(model.text(.helpTitle)).font(.headline)
                        Text(model.text(.helpBody))
                            .font(.system(size: 13)).lineSpacing(6)
                    }.padding(22).frame(maxWidth: 480, alignment: .leading)
                }
                Spacer()
                Button { model.requestSettings() } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.48))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(model.text(.settings))
                .accessibilityLabel(model.text(.settings))
                .accessibilityIdentifier("launcher-settings")
            }
        }
        .padding(24)
    }
}

struct PagedApplicationGrid: View {
    @ObservedObject var model: LauncherModel
    let items: [LauncherItem]
    let columns: Int
    let rows: Int
    let page: Int
    let iconSize: CGFloat
    var animationViewportWidth: CGFloat? = nil
    var scrollOffset: CGFloat = 0
    var isFolderGrid = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var capacity: Int { columns * rows }
    private var count: Int { LauncherModel.pageCount(itemCount: items.count, capacity: capacity) }

    var body: some View {
        GeometryReader { viewport in
            let paging = PageViewportMetrics(contentWidth: viewport.size.width, viewportWidth: animationViewportWidth)
            let spacing = GridMetrics.cellSpacing
            let cellWidth = max(1, (viewport.size.width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
            let cellHeight = max(1, (viewport.size.height - CGFloat(rows - 1) * spacing) / CGFloat(rows))
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { pageIndex in
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cellWidth), spacing: spacing), count: columns), spacing: spacing) {
                        let pageItems = Array(items.dropFirst(pageIndex * capacity).prefix(capacity))
                        // 业务 ID 保持 View 身份稳定，重排才有位移动画，隐藏才有离场动画。
                        ForEach(pageItems) { item in
                            ApplicationTile(model: model, item: item, iconSize: iconSize, width: cellWidth)
                                .frame(width: cellWidth, height: cellHeight)
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.65).combined(with: .opacity))
                        }
                        ForEach(pageItems.count..<capacity, id: \.self) { _ in
                            Color.clear.frame(width: cellWidth, height: cellHeight).contentShape(Rectangle())
                                .onTapGesture { if !isFolderGrid { model.dismissRequested?() } }
                                .onDrop(of: [UTType.launcherItem], delegate: EmptySlotDropDelegate(model: model))
                        }
                    }
                    .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.86), value: items)
                    .frame(width: viewport.size.width, height: viewport.size.height, alignment: .top)
                    .padding(.horizontal, paging.contentInset)
                    .accessibilityHidden(pageIndex != page || (!isFolderGrid && model.openFolderID != nil))
                    .allowsHitTesting(pageIndex == page)
                    .accessibilityScrollAction { edge in
                        // Edge 表示内容移动方向；向前翻页时内容向 leading/top 移动。
                        switch edge {
                        case .leading, .top: model.turnPage(by: 1)
                        case .trailing, .bottom: model.turnPage(by: -1)
                        }
                    }
                }
            }
            .offset(x: -CGFloat(page) * paging.pageStride + scrollOffset)
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88), value: page)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.isScrolling)
            // 先在宽视口内裁切，再居中回原网格尺寸；图标可滑出网格，静止位置与点击范围保持不变。
            .frame(width: paging.viewportWidth, height: viewport.size.height, alignment: .leading)
            .clipped()
            .frame(width: viewport.size.width, height: viewport.size.height)
            .contentShape(Rectangle())
            .accessibilityElement(children: .contain)
            .accessibilityScrollAction { edge in
                switch edge {
                case .leading, .top: model.turnPage(by: 1)
                case .trailing, .bottom: model.turnPage(by: -1)
                }
            }
        }
    }
}

