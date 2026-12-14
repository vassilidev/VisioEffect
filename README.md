<p align="center">
  <img src="docs/icon.png" width="112" alt="">
</p>

<h1 align="center">VisioEffect</h1>

<p align="center">
  Deux doigts sur le front, et tu disparais de ta visio.<br>
  Une app Mac qui ajoute à ta webcam des effets déclenchés par tes gestes, dans Meet, Zoom, Teams et les autres.
</p>

<p align="center">
  <a href="https://vassilidev.github.io/VisioEffect/"><b>Le site</b></a>
</p>

---

## Installer

Il te faut :
- macOS 14 ou plus récent ;
- Xcode ;
- un compte Apple Developer, ajouté dans Xcode → Réglages → Comptes. macOS l'exige pour installer une caméra virtuelle.

```sh
git clone https://github.com/vassilidev/VisioEffect.git
cd VisioEffect
./install.sh
```

Au premier lancement, la fenêtre de l'app te guide pas à pas (« Premiers pas ») :

1. autorise la caméra VisioEffect quand macOS le demande ;
2. sors du cadre quelques secondes : l'app mémorise ton décor ;
3. clique sur « Calibrer mes gestes » et fais chaque geste quand l'app te le montre : elle apprend ta façon de les faire.

## Utiliser

Dans ta visio, choisis la caméra **VisioEffect**, puis fais un geste.

| Geste par défaut | | Effet | Ce qui se passe |
| :---: | --- | --- | --- |
| <img src="docs/gestures/twoFingers.svg" width="72" alt=""> | Deux doigts sur le front | **Téléportation** | Tu deviens un rayon de lumière et tu disparais dans une gerbe d'étincelles |
| <img src="docs/gestures/ok.svg" width="72" alt=""> | Signe OK | **Poussière** | Tu t'effrites en grains emportés par le vent |
| <img src="docs/gestures/hush.svg" width="72" alt=""> | Chut, index sur la bouche | **Fumée de ninja** | Pouf, un nuage de fumée, et plus personne |
| <img src="docs/gestures/threeFingers.svg" width="72" alt=""> | Trois doigts sur le front | **Bug de connexion** | Ton image se déchire, se pixelise et coupe |
|  | à choisir | **Aspiré en spirale** | Tu es aspiré dans un trou noir |
|  | à choisir | **Disparition surprise** | Un de ces styles, au hasard |
| <img src="docs/gestures/fist.svg" width="72" alt=""> | Poing levé | **Aura d'énergie** | Une aura dorée crépite autour de toi tant que tu tiens le geste |
| <img src="docs/gestures/gun.svg" width="72" alt=""> | Pistolet avec les doigts | **Pan !** | Éclair, « PAN ! » et fumée au bout du doigt |
| <img src="docs/gestures/palm.svg" width="72" alt=""> | Paume vers la caméra | **Faux freeze** | Ton image se fige comme une visio qui rame |
| <img src="docs/gestures/headInHand.svg" width="72" alt=""> | Main sur le front, tête lourde | **Pilote automatique** | Un enregistrement de toi en train d'écouter tourne à ta place, sans coupure visible |

- Pour revenir après une disparition, refais n'importe quel geste de disparition.
- Pour le pilote automatique, enregistre-toi avant l'appel avec le bouton « M'enregistrer » : regarde l'écran, hoche la tête, gratte-toi le nez, mais ne parle pas. Refais le geste pour reprendre la main.
- Dans la fenêtre de l'app, chaque effet a son geste, au choix, dessiné à côté, et un bouton pour le tester. Si un geste a du mal à passer, refais « Calibrer mes gestes ». On y trouve aussi l'aperçu, le choix de la webcam, le mode debug et le lancement au démarrage du Mac.
- L'icône dans la barre des menus sert à activer ou couper les effets et à recalibrer le décor.
- Ta webcam ne s'allume que pendant une visio qui utilise la caméra VisioEffect, ou tant que la fenêtre de l'app est ouverte.
- Si les Réactions de macOS sont activées (ballons, confettis…), coupe-les dans le Centre de contrôle → Effets vidéo.

## Créer un effet

```swift
final class MonEffet: Effect {
    override var name: String { "Mon effet" }
    override var summary: String { "Ce qui se passe." }
    override var defaultGesture: Gesture { .fist }

    override func trigger(_ ctx: FrameContext) { /* le geste vient d'être fait */ }
    override func render(_ image: CIImage, _ ctx: FrameContext) -> CIImage { image }
}
```

1. Écris ton effet dans `App/Effects/`.
2. Ajoute-le à `Effect.all`, dans `App/Effect.swift`.
3. Relance `./install.sh`.

Chaque image, ton effet peut lire :
- `ctx.hands`, `ctx.face` et `ctx.person` ;
- la silhouette (`ctx.alpha`) ;
- `ctx.vacant`, le décor sans toi.

Pour dessiner, il passe par `ctx.canvas` : lumière, particules, fumée, texte.

Pour un nouveau style de disparition, hérite plutôt de `Vanish` et ajoute-le à `Vanish.styles`, comme `Smoke.swift`.

## Le projet

```
App/              l'app : capture, suivi des mains et du visage, effets, fenêtre, menu
  Effects/        un fichier par effet
CameraExtension/  la caméra virtuelle « VisioEffect »
Tests/            tests unitaires
docs/             le site
project.yml       le projet Xcode, généré par XcodeGen
```

```sh
./install.sh test    # lance les tests
xcodegen generate    # régénère le projet Xcode après avoir modifié project.yml
```

## Désinstaller

```sh
./uninstall.sh
```
