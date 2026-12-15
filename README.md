<p align="center">
  <img src="docs/icon.png" width="112" alt="">
</p>

<h1 align="center">VisioEffect</h1>

<p align="center">
  Deux doigts sur le front, et tu disparais de ta visio.<br>
  Une app Mac qui ajoute à ta webcam des effets déclenchés par tes gestes, dans Meet, Zoom, Teams et les autres.
</p>

<p align="center">
  <a href="https://github.com/vassilidev/VisioEffect/releases/latest/download/VisioEffect.dmg"><b>Télécharger pour Mac</b></a> · <a href="https://vassilidev.github.io/VisioEffect/">Le site</a>
</p>

---

## Installer

1. Télécharge **[VisioEffect.dmg](https://github.com/vassilidev/VisioEffect/releases/latest/download/VisioEffect.dmg)** (macOS 14 ou plus récent).
2. Ouvre-le et glisse VisioEffect dans Applications.
3. Lance VisioEffect depuis Applications.

L'app est signée et notarisée par Apple. Elle se met ensuite à jour toute seule, jamais pendant une visio.

Au premier lancement, la fenêtre de l'app te guide pas à pas (« Premiers pas ») :

1. autorise ta webcam, puis la caméra VisioEffect quand macOS le demande ;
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
| <img src="docs/gestures/prayer.svg" width="72" alt=""> | Mains jointes devant la poitrine | **Mille bras** | Un soleil doré se lève derrière ta tête et tes bras se multiplient en éventail |
| <img src="docs/gestures/gun.svg" width="72" alt=""> | Pistolet avec les doigts | **Pan !** | Éclair, « PAN ! » et fumée au bout du doigt |
| <img src="docs/gestures/palm.svg" width="72" alt=""> | Paume vers la caméra | **Faux freeze** | Ton image se fige comme une visio qui rame |
| <img src="docs/gestures/headInHand.svg" width="72" alt=""> | Main sur le front, tête lourde | **Pilote automatique** | Un enregistrement de toi en train d'écouter tourne à ta place, sans coupure visible |
| <img src="docs/gestures/swipe.svg" width="72" alt=""> | Balayage rapide de la main | **Flip** | Ton image passe en miroir ; refais-le pour la remettre |
| <img src="docs/gestures/roll.svg" width="72" alt=""> | Moulinet des deux poings | **Tête en bas** | Ton image se retourne la tête en bas ; refais-le pour la remettre |

- Pour revenir après une disparition, refais n'importe quel geste de disparition.
- Pour le pilote automatique, enregistre-toi avant l'appel avec le bouton « M'enregistrer » : regarde l'écran, hoche la tête, gratte-toi le nez, mais ne parle pas. Refais le geste pour reprendre la main.
- Le bouton « Régie » affiche un écran (« Pause café », « Petit souci technique »…) à la place de ton image, quand tu veux. Les textes et les emojis sont à toi, et tu peux ajouter des écrans. Ça se lance aussi depuis la barre des menus, ou avec un geste à choisir. Quand l'app est fermée, l'appel voit un de ces écrans, au hasard.
- Dans la fenêtre de l'app, chaque effet a son geste, au choix, dessiné à côté, et un bouton pour le tester. Si un geste a du mal à passer, refais « Calibrer mes gestes ». On y trouve aussi l'aperçu, le choix de la webcam, le mode debug et le lancement au démarrage du Mac.
- Le décor se tient à jour tout seul : en continu partout où tu n'es pas, et en entier dès que tu sors du cadre. Si la partie derrière toi date un peu, l'app te le dit : sors du cadre 2 secondes avant de disparaître.
- L'icône dans la barre des menus sert à activer ou couper les effets, à recalibrer le décor et à installer une mise à jour tout de suite.
- Ta webcam ne s'allume que pendant une visio qui utilise la caméra VisioEffect, ou quand tu allumes l'aperçu dans l'app.
- Si les Réactions de macOS sont activées (ballons, confettis…), coupe-les dans le Centre de contrôle → Effets vidéo.

## Développer

Il te faut Xcode et un compte Apple Developer, ajouté dans Xcode → Réglages → Comptes : macOS l'exige pour installer une caméra virtuelle.

```sh
git clone https://github.com/vassilidev/VisioEffect.git
cd VisioEffect
./install.sh         # compile, installe dans Applications et ouvre l'app
./install.sh test    # lance les tests
xcodegen generate    # régénère le projet Xcode après avoir modifié project.yml
```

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
App/              l'app : capture, suivi des mains et du visage, décor, effets, fenêtre, menu, mises à jour
  Effects/        un fichier par effet
CameraExtension/  la caméra virtuelle « VisioEffect »
Tests/            tests unitaires
docs/             le site (GitHub Pages)
Signing/          le profil Developer ID, pour signer en CI
.github/          CI : tests à chaque push, release à chaque tag
project.yml       le projet Xcode, généré par XcodeGen
```

## Publier une version

La CI lance les tests à chaque push et à chaque pull request. Pour publier, monte `MARKETING_VERSION` dans `project.yml`, puis pousse le tag de cette version :

```sh
git tag v1.1.0 && git push origin v1.1.0
```

La CI compile, signe avec le Developer ID et envoie l'app à Apple. Apple notarise en quelques minutes, parfois en quelques heures : la release est publiée dès qu'Apple l'accepte. Au-delà de 30 minutes, elle attend en brouillon, et le workflow `Notarized` (toutes les 30 minutes) la publie plus tard. Elle contient `VisioEffect.dmg` pour les gens et `VisioEffect.zip` pour la mise à jour automatique : les apps déjà installées la trouvent d'elles-mêmes.

Il faut une fois ces secrets dans le dépôt (Settings → Secrets and variables → Actions), les mêmes que pour tes autres apps :

| Secret | Quoi |
| --- | --- |
| `DEVELOPER_ID_P12` | le certificat « Developer ID Application » avec sa clé, exporté en .p12, puis `base64 -i cert.p12 \| pbcopy` |
| `DEVELOPER_ID_P12_PASSWORD` | le mot de passe choisi à l'export |
| `NOTARY_APPLE_ID` | l'adresse de ton compte Apple Developer |
| `NOTARY_PASSWORD` | un mot de passe pour app, créé sur account.apple.com |

Le certificat doit figurer dans `Signing/VisioEffect.provisionprofile`, sans quoi macOS refuserait de lancer l'app : la CI le vérifie. Pour refaire ce profil, lance `./install.sh dmg`, puis copie le `Contents/embedded.provisionprofile` de l'app produite.

Sans CI, depuis un Mac où ton compte Apple Developer est dans Xcode :

```sh
./install.sh dmg     # build/release/VisioEffect.dmg et VisioEffect.zip, notarisés
gh release create v1.1.0 build/release/VisioEffect.dmg build/release/VisioEffect.zip
```

## Désinstaller

Glisse VisioEffect d'Applications à la corbeille : macOS propose de retirer sa caméra avec. Pour tout effacer d'un coup, caméra, décor et réglages compris :

```sh
curl -fsSL https://raw.githubusercontent.com/vassilidev/VisioEffect/main/uninstall.sh | bash
```

(ou `./uninstall.sh` depuis le dépôt)
