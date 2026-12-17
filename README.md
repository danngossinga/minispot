<p align="center"><img src="docs/logo/minispot.svg" width="96" alt=""></p>

# minispot

Un mini lecteur Spotify pour Mac, qui vit dans l'encoche. Il affiche le titre en cours dans une petite île noire en haut de l'écran. Passe la souris dessus pour voir les contrôles, clique pour ouvrir tes playlists, ta file d'attente et les sorties de l'artiste.

Pour régler le volume, place la souris sur l'île et fais défiler, à deux doigts ou avec la molette. C'est le volume de Spotify, distinct de celui du Mac. minispot commence à 80 %, puis retient ton dernier réglage.

minispot joue la musique avec Soloist, le lecteur officiel de Spotify. C'est une app native, écrite en Swift.

## Ce qu'il te faut

- Un Mac Apple Silicon (M1 ou plus récent). minispot télécharge la version de Soloist pour Apple Silicon.
- macOS 14 Sonoma ou plus récent.
- Un compte Spotify Premium.

## Installer

1. Dans la page [Versions](https://github.com/danngossinga/minispot/releases/latest), télécharge `minispot-X.Y.Z.zip`.
2. Ouvre le zip, puis glisse `minispot.app` dans le dossier Applications.
3. Ouvre minispot. macOS le bloque : minispot n'est pas encore signé par un développeur reconnu par Apple. Clique sur « Terminé ».
4. Ouvre Réglages Système › Confidentialité et sécurité. Descends jusqu'à la section Sécurité, puis clique sur « Ouvrir quand même » à côté du message sur minispot. Confirme avec ton mot de passe.

macOS redemande cette permission chaque fois que tu installes minispot à la main. Une mise à jour faite par minispot ne devrait pas la redemander.

## Configurer

Au premier lancement, minispot ouvre un assistant qui te guide, étape par étape :

1. **Installer Soloist.** minispot le télécharge depuis le serveur de Spotify, vérifie qu'il est signé par Spotify, puis l'installe.
2. **Créer ta clé Soloist** sur le site de Spotify. Elle reste sur ton Mac.
3. **Créer ton app Spotify** dans le [Dashboard Spotify](https://developer.spotify.com/dashboard) : une app Personal, avec l'URI de retour `minispot://callback`. Tu colles son Client ID dans minispot.
4. **Autoriser le réseau local**, pour que ton téléphone voie minispot.
5. **Choisir minispot** dans la liste des appareils de Spotify, sur ton téléphone ou ton ordinateur. minispot y porte le nom de ton Mac, par exemple « minispot · MacBook Pro de Dan ». Un nom trop long est coupé au milieu.
6. **Afficher tes playlists** : ton navigateur s'ouvre pour que tu donnes ton accord.
7. **Raccourcis clavier** (facultatif) : ⌃⌥Espace pour lecture ou pause, ⌃⌥→ et ⌃⌥← pour suivant et précédent.

Ensuite, l'icône de minispot dans la barre des menus donne sa version, ses mises à jour, son ouverture à l'ouverture de session et ses réglages. Soloist, lui, se met à jour tout seul entre deux écoutes.

## Nouvelles versions

minispot vérifie sur GitHub, au lancement puis une fois par jour, si une nouvelle version est publiée. Quand il en trouve une, l'île l'annonce une fois, et le menu de l'icône propose « Mettre à jour minispot vers X.Y.Z ». Un clic la télécharge, vérifie le fichier, remplace l'app et rouvre minispot ; la musique s'arrête à ce moment-là. macOS peut alors demander ton mot de passe de session, pour que minispot retrouve ta connexion à Spotify : choisis « Toujours autoriser ». « Mettre à jour minispot » sert aussi à vérifier tout de suite.

Si minispot ne peut pas se remplacer, par exemple parce que tu l'as ouvert depuis Téléchargements sans le déplacer, la commande ouvre la page de la version : remplace alors l'app comme à l'installation.

## Signaler un problème

Ouvre un [ticket](https://github.com/danngossinga/minispot/issues/new/choose) : dis ce qui s'est passé, ce que tu attendais, et tes versions de minispot et de macOS.

## Construire à partir du code

Il te faut Xcode 26 (Swift 6.2).

```sh
swift test           # les tests
scripts/bundle.sh    # construit build/minispot.app
scripts/etats.sh     # ouvre minispot en mode « états » : un faux lecteur, sans son, pour voir chaque état de l'île
```

`bundle.sh` signe l'app pour ton Mac seulement. Il lit le numéro de version dans la dernière étiquette `vX.Y.Z` du dépôt.

## Contribuer

Une PR par changement, sur `main`. Le titre de la PR suit [Conventional Commits](https://www.conventionalcommits.org/fr/), en anglais (`feat: …`, `fix: …`, `chore: …`) : il devient le commit fusionné, et c'est à partir de ces titres que les versions et le journal des changements sont préparés. La CI lance les tests et construit l'app sur chaque PR.

## Licence

[MIT](LICENSE). minispot n'est pas affilié à Spotify. Spotify est une marque de Spotify AB.
