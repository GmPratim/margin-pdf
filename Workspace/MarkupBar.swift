import PDFKit
import SwiftUI

struct MarkupBar: View {
  @Bindable var state: ReaderSession
  var body: some View {
    HStack(spacing: 5) {
      IconButton("arrow.uturn.backward", "Undo  (⌘Z)") { state.owner?.undoManager?.undo() }
      IconButton("arrow.uturn.forward", "Redo  (⇧⌘Z)") { state.owner?.undoManager?.redo() }
      Divider().frame(height: 18).padding(.horizontal, 6)
      ForEach(MarkTool.allCases, id: \.self) { item in
        if item == .pen || item == .textBox { Divider().frame(height: 17).padding(.horizontal, 2) }
        let active = state.activeTool == item && !state.pan
        let tint = Color(nsColor: (state.styles[item.key] ?? item.initial).color)
        Button {
          state.chooseTool(item)
        } label: {
          HStack(spacing: 5) {
            glyph(item, tint)

          }.padding(.horizontal, 6).frame(height: 29)
            .foregroundStyle(active ? Color.indigo : Color.primary)
            .background(
              active ? Color.indigo.opacity(0.15) : Color.clear,
              in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(item.rawValue).help(
          "\(item.rawValue)  (\(item.key.uppercased()))"
        )
        .accessibilityAddTraits(active ? .isSelected : []).disabled(!state.canMark)
      }
      Spacer()
      IconButton("bubble.left.and.bubble.right", "Comments  (⌥⌘C)", active: state.showComments) {
        state.showComments.toggle()
      }
      if !state.canMark {
        Label("Read Only", systemImage: "lock").foregroundStyle(.secondary).font(.callout)
          .help("Encrypted, signed or restricted PDF")
      } else {
        IconButton(
          "slider.horizontal.3", "Style Inspector",
          active: state.inspector && state.activeTool != nil
        ) {
          if state.activeTool == nil {
            state.canvas?.clearSelection()
            state.chooseTool(.highlight)
          } else {
            state.inspector.toggle()
          }
        }
      }
      Divider().frame(height: 18).padding(.horizontal, 6)
      Button("Save") { state.owner?.save(nil) }.controlSize(.regular).help("Save  (⌘S)")
    }.padding(.horizontal, 14).frame(height: 41).background(.bar)
  }
  @ViewBuilder func glyph(_ item: MarkTool, _ color: Color) -> some View {
    switch item {
    case .pen:
      Image(systemName: "pencil.tip").font(.system(size: 16, weight: .medium)).frame(width: 21)
    case .marker:
      Image(systemName: "highlighter").font(.system(size: 16, weight: .medium)).frame(width: 21)
    case .eraser: Image(systemName: "eraser").font(.system(size: 16)).frame(width: 21)
    case .textBox: Image(systemName: "textformat").font(.system(size: 16)).frame(width: 21)
    case .note: Image(systemName: "note.text").font(.system(size: 16)).frame(width: 21)
    case .callout: Image(systemName: "text.bubble").font(.system(size: 16)).frame(width: 21)
    case .insert: Image(systemName: "text.insert").frame(width: 18)
    case .replace: Image(systemName: "arrow.triangle.2.circlepath").frame(width: 18)
    default:
      ZStack {
        if item == .highlight {
          RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.88)).frame(width: 21, height: 18)
        }
        Text("A").font(.system(size: 16, weight: .semibold, design: .serif))
          .foregroundStyle(item == .highlight ? Color.black : Color.primary)
        if item == .wave {
          Canvas { c, size in
            var p = Path()
            p.move(to: CGPoint(x: 0, y: 2))
            for n in 1...10 { p.addLine(to: CGPoint(x: n * 2, y: n % 2 == 0 ? 2 : 0)) }
            c.stroke(p, with: .color(color), lineWidth: 1.6)
          }.frame(width: 20, height: 3).offset(y: 9)
        } else if item != .highlight {
          Capsule().fill(color).frame(width: 20, height: 2).offset(y: item == .strike ? 0 : 9)
        }
      }.frame(width: 23, height: 24)
    }
  }
}

private typealias InspectorState<T> = SwiftUI.State<T>
struct StyleInspector: View {
  @Bindable var state: ReaderSession
  let kind: MarkTool
  @InspectorState private var more = false
  @AppStorage(StrokeAssist.key) private var smoothing = true
  @AppStorage("savedStyles") private var saved = Data()
  @AppStorage("customPaletteRGB") private var storedColors = Data()
  @InspectorState private var addingColor = false
  @InspectorState private var draftColor = Color.white
  private var customColors: [Int] {
    (try? JSONDecoder().decode([Int].self, from: storedColors)) ?? []
  }
  private func addColor() {
    var next = style
    next.rgb = MarkStyle.hex(NSColor(draftColor))
    if !(MarkStyle.palette + customColors).contains(next.rgb),
      let encoded = try? JSONEncoder().encode(customColors + [next.rgb])
    {
      storedColors = encoded
    }
    state.updateStyle(next)
    addingColor = false
  }
  var library: [MarkStyle] { (try? JSONDecoder().decode([MarkStyle].self, from: saved)) ?? [] }
  var style: MarkStyle { state.currentStyle }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text(kind.rawValue).font(.headline)
          Spacer()
          Button {
            state.inspector = false
          } label: {
            Image(systemName: "xmark").foregroundStyle(.secondary)
          }
          .buttonStyle(.plain).accessibilityLabel("Close Style Inspector")
        }
        if kind.ink {
          Toggle("Highlighter Smoothing", isOn: $smoothing).toggleStyle(.switch).controlSize(
            .small
          )
          .fixedSize(horizontal: false, vertical: true)
          Text("Align marker strokes to nearby text and straighten pen lines on release.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          Divider()
        }
        if state.editable, let mark = state.selected {
          if !state.moveMode {
            Button(kind.drawing ? "Move or Resize" : "Move Annotation") { state.enableMove() }
          } else {
            Button("Done Moving") { state.selectMode() }
          }
          if kind.drawing {
            if !kind.ink {
              if let text = mark.contents { Text(text).lineLimit(4).textSelection(.enabled) }
              Button(kind == .note ? "Edit Note…" : "Edit Text…") { state.editDrawing(mark) }
            }
            if state.moveMode {
              Text(
                kind == .callout
                  ? "Drag the box, corner, bend or arrow tip."
                  : "Drag to move. Drag the corner to resize."
              ).foregroundStyle(.secondary).font(.callout)
            }
          } else if let text = mark.contents, !text.isEmpty {
            Text(text).lineLimit(5).textSelection(.enabled)
            Button(kind == .replace || kind == .insert ? "Edit Suggestion…" : "Edit Comment…") {
              state.prompt(kind, initial: text) { state.restyle(mark, style, $0) }
            }
          }
          Button(role: .destructive) {
            state.deleteMark()
          } label: {
            Label("Delete Markup", systemImage: "trash")
          }
          .buttonStyle(.borderless)
        } else {
          Text(kind.hint).foregroundStyle(.secondary).font(.callout).fixedSize(
            horizontal: false, vertical: true)
        }
        Divider()
        if kind != .eraser {
          HStack {
            Text(kind.box ? "Text Color" : "Color").fontWeight(.medium)
            Spacer()
            Button {
              draftColor = Color(nsColor: style.color)
              addingColor.toggle()
            } label: {
              Image(systemName: "plus.circle").font(.system(size: 16)).frame(width: 24, height: 22)
            }.buttonStyle(.plain).accessibilityLabel("Add Color").help("Add Color")
          }
          if addingColor {
            VStack(alignment: .leading) {
              ColorPicker("New Color", selection: $draftColor, supportsOpacity: false)
              HStack {
                Button("Cancel") { addingColor = false }
                Spacer()
                Button("Add Color", action: addColor).buttonStyle(.borderedProminent)
              }
            }
          }
          LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
            ForEach(MarkStyle.palette + customColors, id: \.self) { rgb in
              var sample: MarkStyle {
                var updated = style
                updated.rgb = rgb
                return updated
              }
              Button {
                state.updateStyle(sample)
              } label: {
                Circle().fill(Color(nsColor: sample.color)).frame(width: 24, height: 24)
                  .overlay(Circle().stroke(.primary.opacity(0.12)))
                  .padding(3).overlay(
                    Circle().stroke(style.rgb == rgb ? Color.primary : Color.clear, lineWidth: 1.6))
              }.buttonStyle(.plain).accessibilityLabel(String(format: "Color #%06X", rgb))
            }
          }
          ColorPicker(
            "Custom Color",
            selection: Binding(
              get: { Color(nsColor: style.color) },
              set: { color in
                var next = style
                next.rgb = MarkStyle.hex(NSColor(color))
                state.updateStyle(next)
              }), supportsOpacity: false)
          Divider()
          HStack {
            Text("Opacity")
            Spacer()
            TextField(
              "Opacity",
              value: Binding(
                get: { Int(style.opacity) },
                set: { value in
                  var next = style
                  next.opacity = Double(min(100, max(0, value)))
                  state.updateStyle(next)
                }), format: .number
            ).multilineTextAlignment(.trailing).frame(width: 47)
            Text("%").foregroundStyle(.secondary)
          }
          Slider(value: control(\.opacity), in: 0...100, step: 1, onEditingChanged: finish)
            .accessibilityLabel("Opacity")
          if kind.box { TypeControls(state: state, kind: kind) }
          if kind != .highlight && kind != .note && kind != .textBox {
            HStack {
              Text("Thickness")
              Spacer()
              Text("\(style.width,specifier:"%.1f") pt").foregroundStyle(.secondary)
            }
            Slider(
              value: control(\.width), in: 0.5...(kind == .marker ? 48 : kind == .pen ? 20 : 6),
              step: 0.5, onEditingChanged: finish
            )
            .accessibilityLabel("Thickness")
          }
          Divider()
          Button(more ? "Show Less" : "Show More") { more.toggle() }.buttonStyle(.link)
          if more {
            HStack {
              Button("Duplicate Style") {
                var list = library
                list.insert(style, at: 0)
                saved = (try? JSONEncoder().encode(Array(list.prefix(12)))) ?? Data()
              }
              Spacer()
              Button("Reset Style") { state.updateStyle(kind.initial) }
            }.controlSize(.small)
            ForEach(Array(library.enumerated()), id: \.offset) { i, item in
              HStack {
                Button {
                  state.updateStyle(item)
                } label: {
                  HStack {
                    Circle().fill(Color(nsColor: item.color)).frame(width: 15, height: 15)
                    Text("\(Int(item.opacity))% · \(item.width,specifier:"%.1f") pt")
                  }
                }.buttonStyle(.plain)
                Spacer()
                Button {
                  var list = library
                  if list.indices.contains(i) { list.remove(at: i) }
                  saved = (try? JSONEncoder().encode(list)) ?? Data()
                } label: {
                  Image(systemName: "minus.circle")
                }.buttonStyle(.plain).accessibilityLabel("Remove Style")
              }
            }
          }
          if state.editable, let tool = state.tool {
            Divider()
            Button("New \(tool.rawValue)") { state.chooseTool(tool) }
          }
        }
      }.padding(15)
    }.frame(width: 228).background(.bar)
  }
  func control<T>(_ path: WritableKeyPath<MarkStyle, T>) -> Binding<T> {
    Binding(
      get: { style[keyPath: path] },
      set: { value in
        var next = style
        next[keyPath: path] = value
        state.previewStyle = next
      })
  }
  func finish(_ editing: Bool) {
    if !editing, let next = state.previewStyle { state.updateStyle(next) }
  }
}

struct TypeControls: View {
  @Bindable var state: ReaderSession
  let kind: MarkTool
  var type: Typography { state.currentStyle.typography ?? kind.initial.typography ?? Typography() }
  func bind<T>(_ path: WritableKeyPath<Typography, T>, temporary: Bool = false) -> Binding<T> {
    Binding(
      get: { type[keyPath: path] },
      set: { value in
        var next = state.currentStyle
        var t = type
        t[keyPath: path] = value
        next.typography = t
        if temporary { state.previewStyle = next } else { state.updateStyle(next) }
      })
  }
  func finish(_ editing: Bool) {
    if !editing, let next = state.previewStyle { state.updateStyle(next) }
  }
  var body: some View {
    Divider()
    VStack(alignment: .leading, spacing: 11) {
      Picker("Font", selection: bind(\.family)) {
        ForEach(
          ["Helvetica", "Avenir", "Georgia", "Times-Roman", "Menlo", "Courier", "Palatino"],
          id: \.self
        ) { name in
          Text(name == "Times-Roman" ? "Times" : name).tag(name)
        }
      }
      HStack {
        Text("Size")
        Spacer()
        Stepper("\(Int(type.size)) pt", value: bind(\.size), in: 6...96, step: 1)
          .fixedSize()
      }
      Picker("Alignment", selection: bind(\.alignment)) {
        Image(systemName: "text.alignleft").tag(0).accessibilityLabel("Left")
        Image(systemName: "text.aligncenter").tag(1).accessibilityLabel("Center")
        Image(systemName: "text.alignright").tag(2).accessibilityLabel("Right")
      }.pickerStyle(.segmented).labelsHidden()
      Divider()
      ColorPicker(
        "Background",
        selection: Binding(
          get: { Color(nsColor: MarkStyle(rgb: type.fill, opacity: 100, width: 1).color) },
          set: { color in
            var next = state.currentStyle
            var t = type
            t.fill = MarkStyle.hex(NSColor(color))
            if t.background == 0 { t.background = 100 }
            next.typography = t
            state.updateStyle(next)
          }), supportsOpacity: false)
      HStack {
        Text("Fill opacity")
        Spacer()
        Text("\(Int(type.background))%").monospacedDigit()
      }
      Slider(
        value: bind(\.background, temporary: true), in: 0...100, step: 1, onEditingChanged: finish
      ).accessibilityLabel("Fill opacity")
      HStack {
        Text("Border opacity")
        Spacer()
        Text("\(Int(type.border))%").monospacedDigit()
      }
      Slider(value: bind(\.border, temporary: true), in: 0...100, step: 1, onEditingChanged: finish)
        .accessibilityLabel("Border opacity")
    }
  }
}
