import PDFKit
import SwiftUI

private typealias LocalState<T> = SwiftUI.State<T>

struct CommentPanel: View {
  @Bindable var state: ReaderSession
  @LocalState private var filters = false
  var rows: [CommentEntry] { state.comments.filter { $0.matches(state.reviewFilter) } }
  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 10) {
        HStack(spacing: 6) {
          Text("Comments").font(.headline)
          Text(String(rows.count)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
          if state.indexing { ProgressView().controlSize(.small) }
          Spacer()
          IconButton(
            "line.3.horizontal.decrease.circle", "Filter Comments",
            active: filters || state.reviewFilter != ReviewFilter()
          ) { filters.toggle() }
          Button {
            state.showComments = false
          } label: {
            Image(systemName: "xmark")
          }.buttonStyle(.plain).accessibilityLabel("Close Comments")
        }
        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
          TextField("Search comments", text: $state.reviewFilter.query).textFieldStyle(.plain)
          if !state.reviewFilter.query.isEmpty {
            Button {
              state.reviewFilter.query = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
            }.buttonStyle(.plain).accessibilityLabel("Clear Search")
          }
        }.padding(.horizontal, 8).frame(height: 27).background(
          Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
        if filters { filterControls }
      }.padding(12)
      Divider()
      if rows.isEmpty {
        Spacer()
        VStack(spacing: 9) {
          Image(systemName: "bubble.left.and.bubble.right").font(.title2).foregroundStyle(
            .secondary)
          Text(
            state.indexing
              ? "Reading annotations…"
              : state.comments.isEmpty ? "No comments yet" : "No matching comments"
          ).fontWeight(.medium)
          if state.reviewFilter != ReviewFilter() {
            Button("Clear Filters") { state.reviewFilter = ReviewFilter() }
          } else if !state.indexing {
            Text("Marks and notes appear here as you add them.").multilineTextAlignment(.center)
              .foregroundStyle(.secondary).font(.callout)
          }
        }.padding(20)
        Spacer()
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(rows) { item in
                ThreadRow(state: state, item: item).id(item.id)
                Divider()
              }
            }
          }
          .onChange(of: state.selectedToken) { _, id in
            if let id { proxy.scrollTo(id, anchor: .center) }
          }
          .onChange(of: state.comments.count) { _, _ in
            if let id = state.selectedToken { proxy.scrollTo(id, anchor: .center) }
          }
        }
      }
    }.background(.bar)
  }
  var filterControls: some View {
    VStack(spacing: 5) {
      Picker("Tool", selection: $state.reviewFilter.tool) {
        Text("All tools").tag(String?.none)
        ForEach(Set(state.comments.map(\.type)).sorted(), id: \.self) { Text($0).tag(Optional($0)) }
      }
      Picker("Color", selection: $state.reviewFilter.rgb) {
        Text("All colors").tag(Int?.none)
        ForEach(Set(state.comments.map(\.rgb)).sorted(), id: \.self) { hex in
          Label(String(format: "#%06X", hex), systemImage: "circle.fill")
            .foregroundStyle(Color(nsColor: MarkStyle(rgb: hex, opacity: 100, width: 1).color)).tag(
              Optional(hex))
        }
      }
      Picker("Page", selection: $state.reviewFilter.page) {
        Text("All pages").tag(Int?.none)
        ForEach(Set(state.comments.flatMap(\.pages)).sorted(), id: \.self) {
          Text("Page \($0)").tag(Optional($0))
        }
      }
      Picker("Author", selection: $state.reviewFilter.author) {
        Text("All authors").tag(String?.none)
        ForEach(
          Set(state.comments.flatMap { [$0.author] + $0.replies.map { $0.author ?? "Anonymous" } })
            .sorted(), id: \.self
        ) { Text($0).tag(Optional($0)) }
      }
      Button("Clear Filters") { state.reviewFilter = ReviewFilter() }.buttonStyle(.link).disabled(
        state.reviewFilter == ReviewFilter())
    }.controlSize(.small)
  }
}

private struct ThreadRow: View {
  @Bindable var state: ReaderSession
  let item: CommentEntry
  @LocalState private var replying = false
  @LocalState private var draft = ""
  @FocusState private var focused: Bool
  var chosen: Bool { item.id == state.selectedToken }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 7) {
          Circle().fill(Color(nsColor: MarkStyle(rgb: item.rgb, opacity: 100, width: 1).color))
            .overlay(Circle().stroke(.primary.opacity(0.14))).frame(width: 10, height: 10)
          Text(item.type).fontWeight(.semibold)
          Spacer()
          Text("p. \(item.page)").monospacedDigit().foregroundStyle(.secondary).font(.caption)
        }
        if !item.quote.isEmpty {
          Text(item.quote).font(.callout).foregroundStyle(.secondary).lineLimit(chosen ? 12 : 3)
            .padding(.leading, 8)
            .overlay(alignment: .leading) {
              Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 2)
            }
        }
        if !item.text.isEmpty { Text(item.text).lineLimit(chosen ? nil : 4) }
        HStack {
          Text(item.author).lineLimit(1)
          Spacer()
          if let d = item.modified {
            Text(d.formatted(date: .abbreviated, time: .shortened)).lineLimit(1)
          }
        }.font(.caption).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .onTapGesture(count: 2) {
          state.jump(item)
          edit()
        }
        .onTapGesture { state.jump(item) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction { state.jump(item) }
      ForEach(item.replies) { r in
        VStack(alignment: .leading, spacing: 3) {
          HStack {
            Text(r.author ?? "Anonymous").lineLimit(1)
            Spacer()
            Text(r.date.formatted(date: .numeric, time: .shortened))
            if item.editable {
              Button {
                state.changeReplies(item.mark, to: item.replies.filter { $0.id != r.id })
              } label: {
                Image(systemName: "xmark")
              }.buttonStyle(.plain).accessibilityLabel("Delete Reply")
            }
          }.font(.caption).foregroundStyle(.secondary)
          Text(r.body).font(.callout).textSelection(.enabled)
        }.padding(.leading, 10).overlay(alignment: .leading) {
          Rectangle().fill(Color.indigo.opacity(0.35)).frame(width: 2)
        }
      }
      if item.editable {
        HStack(spacing: 14) {
          Button("Reply") {
            state.jump(item)
            replying = true
            DispatchQueue.main.async { focused = true }
          }
          Button("Edit") {
            state.jump(item)
            edit()
          }
          Spacer()
          Button(role: .destructive) {
            state.commit(state.group(item.mark), [], "Delete Markup")
          } label: {
            Image(systemName: "trash")
          }.accessibilityLabel("Delete Annotation")
        }.buttonStyle(.borderless).controlSize(.small)
        if replying {
          TextField("Write a reply", text: $draft, axis: .vertical).lineLimit(1...6).focused(
            $focused
          )
          .onSubmit { post() }.onExitCommand { replying = false }
          HStack {
            Spacer()
            Button("Cancel") {
              replying = false
              draft = ""
            }
            Button("Add Reply") { post() }.disabled(
              draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }.controlSize(.small)
        }
      }
    }.padding(13).background(chosen ? Color.indigo.opacity(0.11) : Color.clear)
      .overlay(alignment: .leading) { if chosen { Rectangle().fill(.indigo).frame(width: 3) } }
  }
  private func post() {
    guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    state.respond(item.mark, body: draft)
    replying = false
    draft = ""
  }
  private func edit() {
    guard item.editable, let kind = MarkPiece.identity(item.mark)?.1 else { return }
    DispatchQueue.main.async {
      if kind.box || kind == .note {
        state.editDrawing(item.mark)
      } else {
        state.prompt(kind, initial: item.text) { value in
          state.restyle(item.mark, MarkStyle.read(item.mark), value)
        }
      }
    }
  }
}

struct MarginPreferences: View {
  @AppStorage("hideAuthor") var hidden = true
  @AppStorage("reviewName") var name = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label("Annotation privacy", systemImage: "hand.raised").font(.title3.bold())
      Toggle("Hide my name from new annotations", isOn: $hidden)
      if !hidden { TextField("Display name", text: $name).textFieldStyle(.roundedBorder) }
      Text(
        hidden
          ? "New annotations and replies have no author name. Existing names stay in the PDF."
          : "Only the display name above will be added to new marks and replies. Leave it blank to stay anonymous."
      )
      .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
      Divider()
      Text(
        "Bookmarks, style presets and recent files stay on this Mac. Use File → Open Recent → Clear Menu to clear the list."
      ).fixedSize(horizontal: false, vertical: true).font(.callout)
    }.padding(24).frame(width: 410)
  }
}
