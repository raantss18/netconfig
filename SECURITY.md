# Sécurité

netconfig administre des équipements réseau : il manipule des identifiants et peut exécuter des
commandes en root. Voici ce qui est fait, et ce qui ne l'est pas encore.

## Mesures en place

- **Local uniquement.** Aucune télémétrie, aucun compte, aucun serveur. L'application ne contacte que
  les adresses que vous scannez et les équipements que vous configurez.
- **Pas d'injection de commandes.** Les outils externes (`ping`, `nmap`, `ip`) sont lancés avec une
  liste d'arguments, jamais via un shell. Les cibles sont validées (pas d'option `-…`, pas de
  métacaractères). Le script de limitation exécuté en root n'est construit qu'à partir de valeurs
  validées : noms d'interface (`[A-Za-z0-9_.-]`, 15 caractères), plages CIDR re-générées depuis des
  entiers, nombres. Aucun texte venant du réseau (nom d'hôte, nom DHCP, bannière) ni aucun nom saisi
  n'entre dans une commande. Des tests couvrent ces cas.
- **Aperçu avant application.** Tout changement sur un équipement est montré intégralement
  (script ou liste des files) et doit être confirmé. En local, l'élévation passe par `pkexec`.
- **SSH : clé d'hôte épinglée** à la première connexion ; tout changement ultérieur est refusé avec
  un avertissement (attaque de l'intercepteur).
- **TLS vérifié par défaut.** Un certificat auto-signé n'est accepté que si vous l'activez pour
  cet équipement précis. Le HTTP en clair vers MikroTik est possible mais signalé.
- **Données non fiables.** Les réponses des appareils scannés sont limitées en taille, les
  redirections ne sont pas suivies, aucun identifiant n'est envoyé pendant la reconnaissance, et les
  bannières sont nettoyées avant affichage.
- **Identifiants.** Stockés dans un fichier séparé, lisible par vous seul (mode 0600 sous Linux,
  stockage privé de l'application sous Android, exclu des sauvegardes). Les clés Wi-Fi sont masquées
  dans les exports de configuration OpenWrt.

## Limites connues

- Les identifiants des connecteurs ne sont **pas chiffrés** sur le disque : toute personne ayant accès
  à votre session peut les lire. Chiffrement par trousseau système prévu (voir `docs/TODO.md`).
- « Accepter un certificat auto-signé » désactive la vérification d'identité pour cet équipement :
  à réserver à un réseau de confiance.
- Le connecteur SSH s'authentifie par mot de passe et attend un compte root (OpenWrt).
- L'APK n'est pas encore signé avec une clé de publication.
- Ne scannez que des réseaux que vous administrez.

## Signaler une faille

Ouvrez un avis de sécurité privé sur GitHub (onglet *Security* → *Report a vulnerability*),
sans publier les détails dans une issue.
