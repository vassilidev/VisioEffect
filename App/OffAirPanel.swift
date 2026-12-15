// The « Régie » panel: pick, edit and launch the off-air screens.
import SwiftUI

struct OffAirPanel: View {
    @ObservedObject var engine: Engine
    let slot: EffectSlot

    private var picked: Binding<Card> {
        Binding(get: { engine.picked }, set: { card in
            if let i = engine.cards.firstIndex(where: { $0.id == card.id }) { engine.cards[i] = card }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Régie").font(Theme.display(30)).fontDesign(nil).foregroundStyle(Theme.blue)
                Text("Un écran à la place de ton image, quand tu veux. Quand VisioEffect est fermé, l’appel voit un de ces écrans, au hasard.")
                    .font(.callout.weight(.medium)).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(engine.cards) { card in
                    Button { engine.pickedCard = card.id } label: { Screen(card: card, picked: card.id == engine.picked.id) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(card.title)
                        .accessibilityAddTraits(card.id == engine.picked.id ? .isSelected : [])
                }
                Button(action: add) {
                    Image(systemName: "plus").font(.title2.weight(.bold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity).aspectRatio(16 / 9, contentMode: .fit)
                        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.ink, style: StrokeStyle(lineWidth: 2, dash: [5, 4])))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ajouter un écran")
            }
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    TextField("Emoji", text: picked.emoji).frame(width: 52).multilineTextAlignment(.center)
                        .help("Contrôle + Commande + Espace ouvre les emojis.")
                    TextField("Titre", text: picked.title)
                }
                TextField("Phrase", text: picked.line)
            }
            .textFieldStyle(.roundedBorder)
            HStack(spacing: 12) {
                if engine.shownCard == engine.picked {
                    Button("Revenir à l’antenne") { engine.goOffAir(nil) }.buttonStyle(PopButton(fill: Theme.green))
                } else {   // another screen is on, or this one before you edited it
                    Button {
                        engine.previewOpen = true
                        engine.goOffAir(engine.picked)
                    } label: { Label(engine.shownCard == nil ? "Passer hors antenne" : "Afficher celui-ci", systemImage: "tv.fill") }
                        .buttonStyle(PopButton())
                }
                Spacer()
                Button(action: remove) { Image(systemName: "trash.fill") }
                    .buttonStyle(PopButton(fill: Theme.paper, small: true))
                    .disabled(engine.cards.count == 1)
                    .help("Supprimer cet écran")
                    .accessibilityLabel("Supprimer cet écran")
            }
            Divider()
            Text("Ou avec un geste, qui lance l’écran sélectionné et te fait revenir :").font(.callout.weight(.medium))
            GesturePicker(slot: slot, engine: engine)
        }
        .padding(18)
        .frame(width: 440)
        .foregroundStyle(Theme.ink)
        .fontDesign(.rounded)
        .tint(Theme.blue)
        .background(Theme.paper)
    }

    private func add() {
        let card = Card(id: engine.cards.map(\.id).max()! + 1, emoji: "👋", title: "Je reviens", line: "Juste une minute")
        engine.cards.append(card)
        engine.pickedCard = card.id
    }

    private func remove() {
        let gone = engine.picked.id
        engine.cards.removeAll { $0.id == gone }
        engine.pickedCard = engine.cards[0].id
    }
}

/// An off-air screen, small.
private struct Screen: View {
    let card: Card
    let picked: Bool

    var body: some View {
        SwiftUI.Canvas { context, size in
            context.withCGContext { cg in
                cg.translateBy(x: 0, y: size.height)
                cg.scaleBy(x: size.width / Engine.size.width, y: -size.height / Engine.size.height)
                cg.textMatrix = .identity
                Placeholder.draw(cg, width: Engine.size.width, height: Engine.size.height, card: card, frame: 0)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(picked ? Theme.blue : Theme.ink.opacity(0.35), lineWidth: picked ? 4 : 1.5))
    }
}
