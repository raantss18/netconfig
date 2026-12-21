# Sécurité

netconfig administre des équipements réseau : il manipule des identifiants et peut exécuter des
commandes en root. Voici ce qui est fait, et ce qui ne l'est pas encore.

## Mesures en place

- **Local uniquement.** Aucune télémétrie, aucun compte, aucun serveur. L'application ne contacte que
  les adresses que vous scannez et les équipements que vous configurez. Seule exception : la recherche
  de mise à jour, qui lit un fichier sur GitHub une fois par jour sans rien envoyer d'autre, et que
  vous pouvez désactiver dans « À propos et mises à jour ».
- **Mises à jour vérifiées.** La description d'une version (`release.json`) est signée en Ed25519 ;
  la clé publique est dans l'application. Le paquet téléchargé (taille et SHA-256) doit correspondre à
  cette description signée, sinon il est supprimé. Seules des adresses `https://github.com` sont
  acceptées. Sur Android, le système exige en plus la même clé de signature que l'application
  installée. Rien n'est installé sans votre accord.
- **Pas d'injection de commandes.** Les outils externes (`ping`, `nmap`, `ip`) sont lancés avec une
  liste d'arguments, jamais via un shell. Les cibles sont validées (pas d'option `-…`, pas de
  métacaractères). Le script de limitation exécuté en root n'est construit qu'à partir de valeurs
  validées : noms d'interface (`[A-Za-z0-9_.-]`, 15 caractères), plages CIDR re-générées depuis des
  entiers, nombres. Aucun texte venant du réseau (nom d'hôte, nom DHCP, bannière) ni aucun nom saisi
  n'entre dans une commande. La présence d'un outil (`nmap`, `iperf3`, `notify-send`) est
  vérifiée par une recherche dans `PATH` faite en Dart, sans shell, pour un nom de programme simple
  (`[A-Za-z0-9._+-]`, 64 caractères au plus). Des tests couvrent ces cas.
- **Aperçu avant application.** Tout changement sur un équipement est montré intégralement
  (script ou liste des files) et doit être confirmé. En local, l'élévation passe par `pkexec`.
- **SSH : clé d'hôte épinglée** à la première connexion ; tout changement ultérieur est refusé avec
  un avertissement (attaque de l'intercepteur).
- **TLS vérifié par défaut.** Un certificat auto-signé n'est accepté que si vous l'activez pour
  cet équipement précis. Le HTTP en clair vers MikroTik est possible mais signalé.
- **Données non fiables.** Les réponses des appareils scannés sont limitées en taille, les
  redirections ne sont pas suivies, aucun identifiant n'est envoyé pendant la reconnaissance, et les
  bannières sont nettoyées avant affichage.
- **Identifiants et données.** Les identifiants sont stockés dans un fichier séparé. Ce fichier,
  l'état du réseau (`state.json`) et les copies de fichiers illisibles (`.corrompu`) sont lisibles
  par vous seul (mode 0600 sous Linux). Sous Android, le stockage privé de l'application est exclu
  des sauvegardes cloud et du transfert d'un appareil à l'autre. Les clés Wi-Fi sont masquées
  dans les exports de configuration OpenWrt.
- **Groupes d'appareils.** Ils ne servent qu'à trier et filtrer : aucune opération de groupe ne
  lance de commande ni ne contacte d'équipement. Le nom est nettoyé (caractères de contrôle et
  invisibles retirés) et limité à 40 caractères, sans doublon (majuscules ignorées) ; les notes à
  200 caractères ; 100 groupes au plus ; identifiant `[0-9a-f]{8}`. Au chargement, une entrée
  illisible est ignorée sans toucher au reste du fichier, et les membres inconnus sont retirés.
- **Carte et positions.** La carte est dessinée hors ligne (fond schématique) : aucune tuile, aucun
  service de cartographie, aucun lien vers une carte externe. Les coordonnées saisies sont lues par
  une grammaire fermée (64 caractères au plus, latitude ≤ 90°, longitude ≤ 180°, minutes et
  secondes < 60) ; l'altitude doit être finie, entre -500 et 9000 m ; la fréquence d'une liaison
  entre 100 et 100 000 MHz. Une position illisible dans `state.json` est ignorée sans toucher au
  reste. Les positions estimées ne sont jamais enregistrées, et aucun azimut n'est calculé à partir
  d'un placement à la main sur le fond schématique.
- **Messages.** Le titre (60 caractères au plus, une ligne) et le texte (500 caractères, 8 lignes
  au plus) sont nettoyés comme les noms de groupe. Sur cette machine, `notify-send` reçoit le titre
  et le texte comme arguments séparés, après `--`, sans shell. Par SSH, le script envoyé est
  constant : le titre et le texte n'y entrent que sous forme de littéraux base64 vérifiés
  (`[A-Za-z0-9+/=]`), l'urgence vient d'une liste fixe, et le script ne lit aucune variable
  d'environnement ; il n'est jamais lancé en root par netconfig (il passe par `runuser` seulement si
  le compte SSH est déjà root). Le canal SSH n'est choisi que pour un connecteur « Passerelle Linux
  / OpenWrt (SSH) » dont l'adresse est exactement celle de l'appareil. Le journal
  (`messages.json`, 0600) garde 200 messages et 5000 résultats au plus ; un fichier illisible donne
  un journal vide sans toucher aux appareils ni aux connecteurs. En démo, rien n'est envoyé.

## Limites connues

- Les identifiants des connecteurs ne sont **pas chiffrés** sur le disque : toute personne ayant accès
  à votre session peut les lire. Chiffrement par trousseau système prévu (voir `docs/TODO.md`).
- « Accepter un certificat auto-signé » désactive la vérification d'identité pour cet équipement :
  à réserver à un réseau de confiance.
- Le connecteur SSH s'authentifie par mot de passe et attend un compte root (OpenWrt).
- Une AppImage placée dans un dossier où vous ne pouvez pas écrire ne peut pas se remplacer : la
  nouvelle version est alors proposée en téléchargement.
- Ne scannez que des réseaux que vous administrez.

## Signaler une faille

Ouvrez un avis de sécurité privé sur GitHub (onglet *Security* → *Report a vulnerability*),
sans publier les détails dans une issue.
