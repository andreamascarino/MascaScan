import MascaScanCore
import SwiftUI

/// Anteprima a sinistra: pagina selezionata in grande, miniature di tutte le pagine sotto,
/// con eliminazione delle pagine non volute (utile con l'ADF).
struct PreviewPane: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if model.pages.isEmpty {
                emptyState
            } else {
                mainImage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(16)
                Divider()
                thumbnails
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    @ViewBuilder private var emptyState: some View {
        if model.isScanning {
            ContentUnavailableView {
                Label("Acquisizione in corso", systemImage: "doc.viewfinder")
            } description: {
                Text(model.statusMessage)
            }
        } else if model.entries.isEmpty && model.searchTimedOut {
            ContentUnavailableView {
                Label("Nessuno scanner trovato", systemImage: "scanner")
            } description: {
                Text("Controlla che lo scanner sia acceso e collegato alla stessa rete del Mac, poi cerca di nuovo.")
            } actions: {
                Button("Cerca di nuovo") { model.searchAgain() }
            }
        } else if model.entries.isEmpty {
            ContentUnavailableView {
                Label("Ricerca scanner in corso", systemImage: "antenna.radiowaves.left.and.right")
            } description: {
                Text("MascaScan cerca gli scanner nella rete locale e quelli collegati al Mac.")
            }
        } else {
            ContentUnavailableView {
                Label("Nessuna anteprima", systemImage: "doc.viewfinder")
            } description: {
                Text("Scegli uno scanner a destra e premi Scansiona.")
            }
        }
    }

    private var currentPage: ScannedPage? {
        model.pages.first { $0.id == model.selectedPageID } ?? model.pages.last
    }

    @ViewBuilder private var mainImage: some View {
        if let page = currentPage, let image = model.previews[page.id] {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .shadow(radius: 3)
                .contextMenu { deleteButton(for: page) }
        } else {
            ProgressView()
        }
    }

    private var thumbnails: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(model.pages) { page in
                        Thumbnail(
                            model: model,
                            page: page,
                            isSelected: page.id == currentPage?.id
                        )
                        .id(page.id)
                    }
                }
                .padding(10)
            }
            .onChange(of: model.pages.count) {
                if let last = model.pages.last { withAnimation { proxy.scrollTo(last.id, anchor: .trailing) } }
            }
        }
        .frame(height: 124)
    }

    private func deleteButton(for page: ScannedPage) -> some View {
        Button("Elimina pagina \(model.pageNumber(of: page))", role: .destructive) {
            model.deletePage(page.id)
        }
        .disabled(model.isBusy)
    }
}

/// Miniatura di una pagina: clic per selezionarla, pulsante × al passaggio del mouse per eliminarla.
private struct Thumbnail: View {
    @Bindable var model: AppModel
    let page: ScannedPage
    let isSelected: Bool
    @State private var isHovering = false

    var body: some View {
        Button {
            model.selectedPageID = page.id
        } label: {
            VStack(spacing: 4) {
                Group {
                    if let image = model.previews[page.id] {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(width: 64, height: 80)
                Text("Pagina \(model.pageNumber(of: page))").font(.caption)
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected ? Color.accentColor : .clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if isHovering && !model.isBusy {
                Button {
                    model.deletePage(page.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .red)
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .help("Elimina questa pagina")
                .offset(x: 4, y: -4)
            }
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Elimina pagina \(model.pageNumber(of: page))", role: .destructive) {
                model.deletePage(page.id)
            }
            .disabled(model.isBusy)
        }
    }
}
