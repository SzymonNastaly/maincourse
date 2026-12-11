import SwiftUI
import UIKit
import WidgetKit

struct RecipeCard {
    let recipe: WidgetRecipes.Recipe
    let image: UIImage?
}

struct RecipeEntry: TimelineEntry {
    let date: Date
    let cookbookId: Int?
    let card: RecipeCard?
}

struct RediscoverView: View {
    let entry: RecipeEntry
    let family: WidgetFamily

    var body: some View {
        if let featured = self.entry.card {
            if self.family != .systemMedium {
                let small = self.family == .systemSmall
                RecipePhoto(card: featured)
                    .overlay { Scrim() }
                    .overlay(alignment: .bottomLeading) {
                        self.caption(featured, titleFont: small ? .footnote.weight(.semibold) : .title2.bold())
                            .padding(small ? 12 : 18)
                    }
            } else {
                HStack(spacing: 0) {
                    RecipePhoto(card: featured)
                        .frame(width: 150)
                        .clipped()
                    VStack(alignment: .leading, spacing: 6) {
                        Eyebrow(text: String(localized: "From your cookbook"))
                        Text(featured.recipe.name)
                            .font(.headline)
                            .foregroundStyle(Color.mcInk)
                            .lineLimit(3)
                        Spacer(minLength: 0)
                        RecipeMeta(recipe: featured.recipe, onPhoto: false)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            RecipeEmptyView()
        }
    }

    private func caption(_ card: RecipeCard, titleFont: Font) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Cook it again?")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.mcLime)
            Text(card.recipe.name)
                .font(titleFont)
                .foregroundStyle(.white)
                .lineLimit(3)
            RecipeMeta(recipe: card.recipe, onPhoto: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Pieces

struct RecipePhoto: View {
    let card: RecipeCard

    var body: some View {
        GeometryReader { proxy in
            Group {
                if let image = self.card.image {
                    Image(uiImage: image)
                        .resizable()
                        .widgetAccentedRenderingMode(.fullColor)
                        .scaledToFill()
                } else {
                    let stops = RecipePlaceholderGradient
                        .stops[RecipePlaceholderGradient.index(for: String(self.card.recipe.id))]
                    LinearGradient(colors: [stops.start, stops.end], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay {
                            Image(systemName: "fork.knife")
                                .font(.title2)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }
}

private struct Scrim: View {
    var body: some View {
        LinearGradient(
            stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.7), location: 1)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

private struct Eyebrow: View {
    let text: String

    var body: some View {
        Text(self.text.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(Color.mcAccent)
    }
}

private struct RecipeMeta: View {
    let recipe: WidgetRecipes.Recipe
    let onPhoto: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let minutes = self.recipe.totalMinutes {
                Label {
                    Text("\(minutes) min").font(.mcMono(.caption))
                } icon: {
                    Image(systemName: "clock")
                }
            }
            if let savedAt = self.recipe.savedAt {
                Label {
                    Text(savedAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                } icon: {
                    Image(systemName: "bookmark")
                }
            }
        }
        .font(.caption)
        .labelStyle(CompactLabelStyle())
        .foregroundStyle(self.onPhoto ? Color.white.opacity(0.85) : Color.mcBody)
        .lineLimit(1)
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

struct RecipeEmptyView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "book.closed")
                .font(.title3)
                .foregroundStyle(Color.mcAccent)
            Text("Save a recipe")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.mcInk)
            Text("Share one from Safari or Instagram to MainCourse.")
                .font(.caption)
                .foregroundStyle(Color.mcBody)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(4)
    }
}
