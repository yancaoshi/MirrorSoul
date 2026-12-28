import SwiftUI
import UIKit

/// The app icons to choose from (PRD D12). The cat is the default.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case cat, dog, man, woman

    var id: String { rawValue }

    /// The alternate icon's asset name; nil is the default icon.
    var iconName: String? {
        switch self {
        case .cat: nil
        case .dog: "AppIconDog"
        case .man: "AppIconMan"
        case .woman: "AppIconWoman"
        }
    }

    var preview: String {
        switch self {
        case .cat: "IconCat"
        case .dog: "IconDog"
        case .man: "IconMan"
        case .woman: "IconWoman"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .cat: "Cat"
        case .dog: "Dog"
        case .man: "Man"
        case .woman: "Woman"
        }
    }

    @MainActor static var current: AppIconChoice {
        allCases.first { $0.iconName == UIApplication.shared.alternateIconName } ?? .cat
    }
}

struct IconSettingsView: View {
    @State private var chosen = AppIconChoice.current

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 16)], spacing: 18) {
                ForEach(AppIconChoice.allCases) { choice in
                    Button {
                        choose(choice)
                    } label: {
                        VStack(spacing: 8) {
                            Image(choice.preview)
                                .resizable()
                                .aspectRatio(1, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous)
                                    .strokeBorder(.tint, lineWidth: chosen == choice ? 3 : 0))
                            Text(choice.title)
                                .font(.subheadline.weight(chosen == choice ? .semibold : .regular))
                        }
                    }
                    .buttonStyle(.pressableCard)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(choice.title))
                    .accessibilityAddTraits(chosen == choice ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("icon.\(choice.rawValue)")
                }
            }
            .padding(20)
        }
        .background(Warmth.background.ignoresSafeArea())
        .navigationTitle(Text("Icon"))
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: chosen)
    }

    /// iOS confirms the change with its own alert.
    private func choose(_ choice: AppIconChoice) {
        guard choice != chosen else { return }
        chosen = choice
        Task {
            // Back to the truth if iOS refused.
            do { try await UIApplication.shared.setAlternateIconName(choice.iconName) } catch { chosen = AppIconChoice.current }
        }
    }
}
