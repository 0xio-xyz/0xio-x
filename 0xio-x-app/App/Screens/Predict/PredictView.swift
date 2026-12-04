import SwiftUI
import XKit

struct PredictView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.predict, board = p.board(at: model.now), world = p.world
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text("Predict").font(.x(.display)).tracking(-0.56).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Button { model.openPredictSearch() } label: { XIcon(name: .search, size: 20).frame(width: 40, height: 40).contentShape(Rectangle()) }
                        .pressable(0.9).accessibilityLabel("Search markets")
                    BalanceChips()
                }
                .frame(height: 44)
                .padding(.top, 12)
                if !p.loaded || !world.loaded {
                    ForEach(0..<3, id: \.self) { i in
                        RoundedRectangle(cornerRadius: X.r2, style: .continuous).fill(X.card).frame(height: i == 0 ? 360 : 92).opacity(0.6).padding(.top, i == 0 ? 14 : 12)
                    }
                } else if p.failed && board.count == 0 && !world.shown {
                    Text("Markets unavailable").font(.x(.title, .semibold)).foregroundStyle(X.muted).frame(maxWidth: .infinity).frame(height: 170).padding(.top, 14)
                } else {
                    if world.shown {
                        ForEach(Array(world.sections.enumerated()), id: \.element.id) { i, s in
                            WorldSectionView(section: s).padding(.top, i == 0 ? 14 : 36).id(s.id)
                        }
                    }
                    Group {
                        if let h = board.hero { PredictCard(listed: h, dark: true) } else if !world.shown { PredictEmptyHero(lastEnded: board.lastEnded) }
                    }
                    .padding(.top, world.shown ? 36 : 14)
                    PredictTiles(board: board).padding(.top, 12)
                    ForEach(board.sections) { s in
                        PredictSectionView(section: s).padding(.top, 36).id(s.topic.rawValue)
                    }
                    if board.count > 0 {
                        HStack(spacing: 4) {
                            Text("\(board.count)").font(.x(.value, .semibold)).foregroundStyle(X.ink)
                            Text(board.count == 1 ? "market" : "markets").font(.x(.value)).foregroundStyle(X.muted)
                        }
                        .frame(maxWidth: .infinity).frame(height: 18).padding(.top, 18).id("footer")
                        .onAppear { Task { await p.loadMore() } }
                    }
                }
                Color.clear.frame(height: 130)
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .refreshable { await p.refresh() }
        .background(X.paper)
        #if DEBUG
        .task(id: p.loaded) {
            guard p.loaded, let to = DebugScene.arg("-XScrollTo") else { return }
            try? await Task.sleep(for: .seconds(2))
            proxy.scrollTo(to, anchor: to == "footer" ? .bottom : .top)
        }
        #endif
        }
    }
}

struct PredictSearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let t = Int64(model.now.timeIntervalSince1970), q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = model.predict.list.filter(\.market.listed).sorted { PredictBoard.order($0, $1, at: t) }
        let hits = all.filter { q.isEmpty || $0.market.title.lowercased().contains(q) }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    XIcon(name: .search, size: 18, color: X.muted)
                    TextField("", text: $query, prompt: Text("Search markets").foregroundStyle(X.muted))
                        .font(.x(.body, .regular)).focused($focused).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                }
                .padding(.horizontal, 16).frame(height: 44).well(22)
                Button("Cancel") { model.pop() }.font(.x(.body, .medium)).foregroundStyle(X.accent).fixedSize()
            }
            .padding(.horizontal, 16).padding(.top, 8)
            ScrollView {
                VStack(spacing: 0) {
                    if hits.isEmpty {
                        Text("No market named \"" + query + "\"").font(.x(.body, .medium)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity).frame(height: 44)
                    } else {
                        VStack(spacing: 0) { ForEach(hits) { CompactRow(listed: $0) } }.padding(4).background(RaisedShape(radius: 18))
                    }
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
        .background(X.paper)
        .onAppear { focused = true }
    }
}
