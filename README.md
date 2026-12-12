# Moto LED Sync — base iOS 0.3.0

Application SwiftUI native iPhone destinée à lire des fichiers audio locaux et à piloter un contrôleur de guirlande LED en Bluetooth LE.

## Fonctions présentes dans le code

- Import multiple depuis le sélecteur de fichiers iOS ; copie dans le dossier privé Documents de l’application.
- Bibliothèque locale reconstruite au démarrage depuis Documents.
- Lecture locale via `AVAudioEngine` et `AVAudioPlayerNode` ; aucun microphone n’est ouvert.
- Analyse numérique du signal de sortie du lecteur, avec transformée discrète de Fourier (Accelerate) et estimation de trois bandes : basses (40–250 Hz), médiums (250–2 000 Hz), aigus (2 000–9 000 Hz).
- Interface de lecture, progression, navigation, réglage RGB, luminosité et vitesse.
- Recherche BLE sans filtre, pour ne pas manquer les contrôleurs qui n’annoncent pas le service FFF0.
- Inventaire des services et caractéristiques Bluetooth exposés par le boîtier.
- Commandes expérimentales séparées, basées sur le protocole public MELK-OA10.
- Mode audio en arrière-plan déclaré dans Info.plist.

## Ce qui n’est pas encore validé

1. Le contrôleur `MELK-OA0000D` n’a pas été identifié électriquement/protocoliquement. Le nom commercial ou Bluetooth ne prouve pas qu’il accepte les commandes MELK-OA10.
2. Le code sait inventorier les services et caractéristiques BLE, mais la compatibilité des commandes, les modes et les valeurs devront être confirmés sur le boîtier réel.
3. L’analyse fréquentielle est une première version : les seuils et gains sont à calibrer à l’écoute. La synchronisation automatique est facultative dans l’interface et ne doit être testée qu’à l’arrêt.
4. Ce dépôt n’a pas été compilé avec Xcode dans cet environnement et n’a pas été testé sur un iPhone physique. La compilation doit réussir avant tout essai matériel.

## Générer le projet Xcode

Le projet est généré avec XcodeGen. Sur un Mac équipé de Xcode :

```sh
brew install xcodegen
cd MotoLEDSync
xcodegen generate
open MotoLEDSync.xcodeproj
```

Dans Xcode, sélectionner la cible iPhone, vérifier la signature automatique et choisir son compte Apple. Le bundle ID de départ est `fr.motoledsync.app` ; le modifier si nécessaire.

## Compilation sans acheter de Mac

Le fichier `.github/workflows/build-ios.yml` compile automatiquement la cible simulateur sur un exécuteur macOS GitHub Actions. Pour en bénéficier gratuitement, le dépôt doit être public et les runners standard doivent être utilisés. Cela rend le code public : ne jamais y placer de mot de passe, certificat privé, clé API ou données personnelles.

La compilation simulateur ne produit PAS une application installable sur iPhone. Pour tester sur ton iPhone, il faut une compilation signée. Apple permet de tester avec une équipe personnelle Xcode gratuite, mais les profils de signature expirent après 7 jours : il faut alors reconstruire et réinstaller l’application. Voir la documentation Apple citée plus bas.

## Procédure GitHub Actions

1. Créer un dépôt GitHub public vide.
2. Envoyer le contenu de ce dossier à la racine du dépôt (le dossier `.github` doit donc être à la racine).
3. Ouvrir l’onglet **Actions** et lancer **Vérifier et compiler Moto LED Sync**.
4. Télécharger l’artefact `MotoLEDSync-build` si la compilation réussit. C’est une application de simulateur, pas un IPA pour iPhone.

## Essais Bluetooth prudents

- Faire les essais moto à l’arrêt, moteur coupé si possible.
- Commencer par rechercher et connecter le boîtier, puis relever la liste des services et caractéristiques affichée dans l’écran Bluetooth.
- Ne pas envoyer de trames MELK-OA10 tant que l’identifiant du service et les propriétés de la caractéristique d’écriture ne sont pas confirmés et que les commandes n’ont pas été testées progressivement.
- Ne jamais manipuler l’iPhone en roulant.

## Références techniques

- Protocole MELK-Lamp : https://github.com/wporter82/lotus-lamp-python
- Étude LotusLampX : https://github.com/l0lsec/LotusLampX
- GitHub Actions, exécuteurs standard gratuits sur dépôts publics : https://docs.github.com/fr/actions/reference/workflows-and-actions/workflow-syntax
- Apple, compte développeur personnel et expiration des profils de test après 7 jours : https://developer.apple.com/help/account/basics/about-your-developer-account/

## Protocole LotusLamp X intégré (0.3.0)

Le contrôleur BLE utilise maintenant les trames E1 publiques documentées pour LotusLamp X / MELK-OA10 :
- service `FFF0`, écriture `FFF3` sans réponse, notification `FFF4` si disponible ;
- trames de 9 octets `7E LEN CMD D0 D1 D2 D3 00 EF` ;
- couleur `7E 07 05 03 RR GG BB 10 EF` ;
- luminosité `7E 07 01 XX FF FF FF 00 EF` (0–100) ;
- vitesse `7E 04 02 XX FF FF FF 00 EF` (0–100) ;
- animation `7E 07 03 XX FF FF FF 00 EF` (ID 0–212 documentés pour OA10).

Les trames sont espacées de 100 ms pour respecter les recommandations publiques et éviter de saturer le canal BLE. L'extinction utilise la couleur noire documentée plutôt qu'une commande ON/OFF dont les variantes publiées ne sont pas concordantes.

**Limite de compatibilité :** la documentation publique consultée valide explicitement des contrôleurs MELK-OA10 (dont OA10 5F), pas précisément la référence `MELK-OA0000D`. L'application utilise le protocole LotusLamp X correspondant et recherche FFF0/FFF3 ; le fonctionnement effectif sur ce boîtier doit être confirmé lors du premier essai. Les identifiants de scènes, les commandes micro/timer et certaines commandes avancées ne sont pas envoyés tant que leurs trames exactes ne sont pas suffisamment établies.
