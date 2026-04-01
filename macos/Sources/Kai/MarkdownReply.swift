import AppKit
import SwiftUI

struct MarkdownReply: View {
    let source: String
    @State private var copied: Bool?

    struct Block: Identifiable {
        let id: Int
        let structure: [PresentationIntent.IntentType]
        var content: AttributedString
    }

    static func blocks(_ source: String) -> [Block] {
        guard let parsed = try? AttributedString(markdown: source), !parsed.characters.isEmpty else {
            return [Block(id: 0, structure: [], content: AttributedString(source))]
        }
        var output: [Block] = []
        for run in parsed.runs {
            let intent = run.presentationIntent?.components ?? []
            var fragment = AttributedString(parsed[run.range])
            if let link = run.link, !["http", "https", "mailto"].contains(link.scheme?.lowercased()) {
                fragment.link = nil
            }
            let id = intent.first?.identity ?? 0
            if output.last?.id == id {
                output[output.count - 1].content.append(fragment)
            } else {
                output.append(Block(id: id, structure: intent, content: fragment))
            }
        }
        return output
    }

    var body: some View {
        let segments = Self.blocks(source)
        let groups = segments.chunkedByTable()
        VStack(alignment: .leading, spacing: 13) {
            ForEach(groups.indices, id: \.self) { index in
                let group = groups[index]
                if group.first?.tableID != nil {
                    table(group)
                } else if let paragraph = group.first {
                    block(paragraph)
                }
            }
            copyResponse
        }
        .textSelection(.enabled)
        .onChange(of: source) { _, _ in copied = nil }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { copied = nil }
        }
    }

    private var copyResponse: some View {
        HStack(spacing: 8) {
            Button {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                copied = pasteboard.setString(source, forType: .string)
            } label: {
                Label(
                    copied == true ? "Copied" : "Copy",
                    systemImage: copied == true ? "checkmark" : "document.on.document"
                )
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Copy response")
            .accessibilityValue(copied == true ? "Copied" : "")
            .help("Copy response")

            if copied == false {
                Text("Could not copy response.").foregroundStyle(.red)
            }
        }
        .font(.caption)
    }

    @ViewBuilder
    private func block(_ block: Block) -> some View {
        if case .header(let level) = block.structure.first?.kind {
            Text(block.content).font(level < 3 ? .title3.weight(.semibold) : .headline)
                .accessibilityAddTraits(.isHeader)
        } else if case .codeBlock(let language) = block.structure.first?.kind {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(language ?? "Code").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(String(block.content.characters), forType: .string)
                    } label: {
                        Label("Copy code", systemImage: "document.on.document").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Copy code")
                }
                ScrollView(.horizontal) {
                    Text(block.content).font(.system(.callout, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(13)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        } else if case .thematicBreak = block.structure.first?.kind {
            Divider()
        } else if let item = block.listItem {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.marker).foregroundStyle(.secondary).frame(minWidth: 15, alignment: .trailing)
                Text(block.content)
            }
            .padding(.leading, CGFloat(item.depth - 1) * 18)
        } else if block.structure.contains(where: { $0.kind == .blockQuote }) {
            Text(block.content)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Capsule().fill(.tertiary).frame(width: 3)
                }
        } else {
            Text(block.content)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func table(_ cells: [Block]) -> some View {
        let rows = cells.reduce(into: [[Block]]()) { result, cell in
            if result.last?.first?.rowID == cell.rowID {
                result[result.count - 1].append(cell)
            } else {
                result.append([cell])
            }
        }
        return ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 9) {
                ForEach(rows.indices, id: \.self) { index in
                    GridRow {
                        ForEach(rows[index]) { cell in
                            Text(cell.content)
                                .fontWeight(index == 0 ? .semibold : .regular)
                                .padding(.horizontal, 5)
                        }
                    }
                    if index < rows.count - 1 {
                        Divider().gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
            .padding(12)
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }
}

private extension MarkdownReply.Block {
    var tableID: Int? {
        structure.first { if case .table = $0.kind { true } else { false } }?.identity
    }

    var rowID: Int? {
        structure.first {
            switch $0.kind {
            case .tableHeaderRow, .tableRow: true
            default: false
            }
        }?.identity
    }

    var listItem: (marker: String, depth: Int)? {
        let lists = structure.filter { $0.kind == .orderedList || $0.kind == .unorderedList }
        guard let list = lists.first,
              let item = structure.first(where: { if case .listItem = $0.kind { true } else { false } }),
              case .listItem(let number) = item.kind else { return nil }
        return (list.kind == .orderedList ? "\(number)." : "•", lists.count)
    }
}

private extension Array where Element == MarkdownReply.Block {
    func chunkedByTable() -> [[Element]] {
        reduce(into: []) { output, item in
            if let table = item.tableID, output.last?.first?.tableID == table {
                output[output.count - 1].append(item)
            } else {
                output.append([item])
            }
        }
    }
}
