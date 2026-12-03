import SwiftUI
import MapKit

/// Glass search capsule with a morphing close button and a glass results card.
struct SearchOverlay: View {
    @ObservedObject var search: AddressSearch
    var focus: FocusState<Bool>.Binding
    var onSelect: (Destination) -> Void

    @Namespace private var glassNamespace

    private var isFocused: Bool { focus.wrappedValue }

    var body: some View {
        VStack(spacing: 10) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    field
                    if isFocused {
                        Button {
                            search.query = ""
                            focus.wrappedValue = false
                        } label: {
                            Image(systemName: "xmark")
                                .font(.body.weight(.semibold))
                                .frame(width: 52, height: 52)
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .glassEffectID("close", in: glassNamespace)
                        .accessibilityLabel("Cancel search")
                    }
                }
            }

            if isFocused && !search.results.isEmpty {
                results
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .animation(.smooth, value: isFocused)
        .animation(.smooth, value: search.results.count)
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search an address or place", text: $search.query)
                .focused(focus)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textContentType(.fullStreetAddress)
                .onSubmit {
                    if let first = search.results.first { select(first) }
                }
            if !search.query.isEmpty {
                Button {
                    search.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
        .glassEffect(.regular.interactive(), in: .capsule)
        .glassEffectID("field", in: glassNamespace)
    }

    private var results: some View {
        let items = Array(search.results.prefix(6).enumerated())
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(items, id: \.offset) { index, completion in
                Button {
                    select(completion)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(completion.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if !completion.subtitle.isEmpty {
                                Text(completion.subtitle)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)

                if index < items.count - 1 {
                    Divider().padding(.leading, 56)
                }
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
    }

    private func select(_ completion: MKLocalSearchCompletion) {
        Task {
            if let destination = await search.resolve(completion) {
                onSelect(destination)
            }
            search.query = ""
            focus.wrappedValue = false
        }
    }
}
