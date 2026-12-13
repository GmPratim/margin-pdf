import AppKit
import SwiftUI
import UniformTypeIdentifiers

private typealias WelcomeState<T> = SwiftUI.State<T>
struct Welcome: View {
  unowned let app: MarginApp
  weak var host: MarginWindow?
  @AppStorage("recentFiles") private var history = Data()
  @WelcomeState private var targeted = false
  @WelcomeState private var hovered: Data?
  @WelcomeState private var invalid = false
  @Environment(\.colorScheme) private var scheme
  private var files: [FileAccess.Record] {
    (try? PropertyListDecoder().decode([FileAccess.Record].self, from: history)) ?? []
  }
  var body: some View {
    HStack(spacing: 0) {
      VStack(spacing: 0) {
        Spacer()
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 116, height: 116)
        Text("Margin").font(.system(size: 36, weight: .bold)).tracking(-1.3).padding(.top, 4)
        Text("Read and annotate PDFs").font(.title3).foregroundStyle(.secondary).padding(.top, 5)
        Button {
          app.choose(host)
        } label: {
          Label("Choose a PDF", systemImage: "folder").frame(width: 164, height: 26)
        }.controlSize(.large).buttonStyle(.borderedProminent).tint(.indigo)
          .keyboardShortcut(.defaultAction).padding(.top, 36)
        Text(
          targeted
            ? "Drop to open" : invalid ? "Choose a file ending in .pdf" : "or drag a PDF here"
        )
        .foregroundStyle(targeted ? Color.indigo : Color.secondary).padding(.top, 12)
        Spacer()
      }.frame(width: 404).frame(maxHeight: .infinity)
        .background(
          LinearGradient(
            colors: [
              Color.indigo.opacity(scheme == .dark ? 0.18 : 0.045), Color.blue.opacity(0.08),
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
      Divider()
      VStack(alignment: .leading, spacing: 0) {
        HStack {
          Text("Recent PDFs").font(.system(size: 17, weight: .semibold))
          Spacer()
          if !files.isEmpty {
            Menu {
              Button("Clear Recent Files") { app.clear() }
            } label: {
              Image(systemName: "ellipsis.circle")
            }.menuStyle(.borderlessButton).menuIndicator(.hidden)
              .frame(width: 24).accessibilityLabel("Recent file options")
          }
        }.padding(.horizontal, 26).padding(.top, 44).padding(.bottom, 15)
        if files.isEmpty {
          VStack(spacing: 11) {
            Image(systemName: "clock").font(.system(size: 32, weight: .light)).foregroundStyle(
              .tertiary)
            Text("No recent PDFs").font(.headline)
            Text("Files you open will appear here.").foregroundStyle(.secondary)
          }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 65)
        } else {
          ScrollView {
            LazyVStack(spacing: 2) {
              ForEach(files, id: \.data) { file in
                Button {
                  app.openRecent(file, from: host)
                } label: {
                  HStack(spacing: 13) {
                    Image(systemName: "doc.richtext").font(.system(size: 23, weight: .light))
                      .foregroundStyle(.indigo)
                    Text(file.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                      .truncationMode(.middle)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                  }.padding(.horizontal, 12).frame(height: 48).contentShape(Rectangle())
                    .background(
                      hovered == file.data ? Color.primary.opacity(0.06) : Color.clear,
                      in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).onHover { over in hovered = over ? file.data : nil }.help(
                  file.name)
              }
            }.padding(.horizontal, 14)
          }.padding(.bottom, 16)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity).background(
        Color(nsColor: .controlBackgroundColor))
    }.frame(maxWidth: .infinity, maxHeight: .infinity).ignoresSafeArea()
      .overlay {
        if targeted {
          RoundedRectangle(cornerRadius: 18).strokeBorder(
            .indigo, style: StrokeStyle(lineWidth: 2, dash: [6, 5])
          ).padding(9).allowsHitTesting(false)
        }
      }
      .dropDestination(for: URL.self) { urls, _ in
        let selected = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "pdf" }
        invalid = selected.isEmpty
        for file in selected { MarginApp.open(file, from: host) }
        return !invalid
      } isTargeted: {
        targeted = $0
      }
  }
}
