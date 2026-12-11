import MascaScanCore
import SwiftUI

/// Anteprima a sinistra: pagina selezionata in grande, miniature sotto se le pagine sono più di una.
struct PreviewPane: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if model.pages.isEmpty {
                ContentUnavailableView {
                    Label(model.isScanning ? "Acquisizione in corso" : "Nessuna anteprima", systemImage: "doc.viewfinder")
                } description: {
                    Text(model.isScanning ? model.statusMessage : "Scegli uno scanner a destra e premi Scansiona.")
                }
            } else {
                mainImage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(16)
                if model.pages.count > 1 {
                    Divider()
                    thumbnails
                }
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private var currentPage: ScannedPage? {
        model.pages.first { $0.id == model.selectedPageID } ?? model.pages.last
    }

    @ViewBuilder private var mainImage: some View {
        if let page = currentPage, let image = model.previews[page.id] {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.medium)
                .aspectRatio(contentMode: .fit)
                .shadow(radius: 3)
        } else {
            ProgressView()
        }
    }

    private var thumbnails: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(model.pages) { page in
                    Button {
                        model.selectedPageID = page.id
                    } label: {
                        VStack(spacing: 4) {
                            if let image = model.previews[page.id] {
                                Image(decorative: image, scale: 1)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(height: 72)
                            }
                            Text("Pagina \(page.index + 1)").font(.caption)
                        }
                        .padding(4)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(page.id == currentPage?.id ? Color.accentColor : .clear, lineWidth: 2)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
        }
        .frame(height: 112)
    }
}
