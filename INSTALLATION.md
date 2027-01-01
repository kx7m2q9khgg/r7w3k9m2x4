# Installer ChienCam

Ouvre cette page sur chaque iPhone et suis seulement sa partie.

## iPhone de la maison (près du chien)

Il faut iOS 27 et le Wi-Fi.

**1. Installe ces deux apps gratuites**

- [a-Shell mini](https://apps.apple.com/app/id1543537943)
- [WireGuard](https://apps.apple.com/app/id1441195209)

**2. Ouvre a-Shell mini, colle cette ligne et valide**

```
curl -fsSL https://raw.githubusercontent.com/FrizzleM/siboot/main/ashell/install.sh | sh
```

Touche **Autoriser** si l'iPhone demande l'accès au réseau local.

**3. Dans l'écran qui s'ouvre, choisis « IPA personnalisé » et colle ce lien**

```
https://github.com/kx7m2q9khgg/r7w3k9m2x4/releases/download/chiencam/ChienCam.ipa
```

**4. Touche « Installer » et réponds à ce qui s'affiche**

- **Loopback** : enregistre le fichier, puis dans WireGuard touche **+**, « Créer depuis un fichier », choisis-le et active-le.
- **Mode développeur** : Réglages > Confidentialité et sécurité > Mode développeur. L'iPhone redémarre, puis tape `siboot` dans a-Shell mini pour reprendre.
- **Jumelage** : au même endroit dans Réglages, tout en bas, touche la ligne siboot et entre le code affiché.
- **Compte Apple** : prends de préférence un compte secondaire, siboot est un outil non officiel.

**5. Autorise l'app** : Réglages > Général > VPN et gestion de l'appareil > ton compte > Faire confiance.

**6. Ouvre ChienCam** : même code secret que d'habitude, mot de passe du relais Metered, **Démarrer l'écoute**. Accepte le micro, la caméra et les notifications, puis verrouille l'iPhone et laisse-le branché.

Ferme l'ancienne page Station sur ce téléphone, sinon les deux se gênent.

## Ton iPhone (celui que tu emportes)

Rien à installer.

1. Ouvre [la page Viewer](https://kx7m2q9khgg.github.io/r7w3k9m2x4/indexv5t.html) dans Safari.
2. Partager > **Sur l'écran d'accueil**.
3. Ouvre l'icône, mets le même code, colle le mot de passe du relais dans **Avancé**, puis touche **Viewer**.

## À savoir

- L'app dure 7 jours. Avant la fin, ouvre siboot > **Mes apps** > **Tout renouveler**.
- Écran verrouillé : le son marche, iOS coupe la caméra.
- Après un redémarrage, ouvre ChienCam une fois.
- Ne balaie pas ChienCam vers le haut dans le multitâche.
