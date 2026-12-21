# Sécurité

netconfig administre des équipements réseau : il manipule des identifiants et peut exécuter des
commandes en root. Voici ce qui est fait, et ce qui ne l'est pas encore.

## Mesures en place

- **Local uniquement.** Aucune télémétrie, aucun compte, aucun serveur distant (la page de test
  locale, ouverte à la demande et pour un temps limité, est décrite plus bas). L'application ne contacte que
  les adresses que vous scannez et les équipements que vous configurez. Seule exception : la recherche
  de mise à jour, qui lit un fichier sur GitHub une fois par jour sans rien envoyer d'autre, et que
  vous pouvez désactiver dans « À propos et mises à jour » ; et le test de débit vers Internet,
  lancé seulement à la main et après votre accord donné dans l'application (voir plus bas).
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
  (`[A-Za-z0-9._+-]`, 64 caractères au plus). Les noms et notes de groupe, les coordonnées et le
  texte des messages n'entrent jamais dans une commande. Si un groupe sert un jour à agir sur un
  équipement (limites, quotas), seul son identifiant (`^[0-9a-f]{8}$`) et des adresses IP
  re-générées depuis des entiers y entreront. Les messages passent par SSH en base64 dans un script
  constant, et en local comme arguments séparés après `--`. Des tests couvrent ces cas.
- **Aperçu avant application.** Tout changement sur un équipement est montré intégralement
  (script ou liste des files) et doit être confirmé. En local, l'élévation passe par `pkexec`.
- **SSH : clé d'hôte épinglée** à la première connexion ; tout changement ultérieur est refusé avec
  un avertissement (attaque de l'intercepteur).
- **TLS vérifié par défaut.** Un certificat auto-signé n'est accepté que si vous l'activez pour
  cet équipement précis. Le HTTP en clair vers MikroTik est possible mais signalé.
- **Données non fiables.** Les réponses des appareils scannés sont limitées en taille, les
  redirections ne sont pas suivies, aucun identifiant n'est envoyé pendant la reconnaissance, et les
  bannières sont nettoyées avant affichage.
- **Identifiants et données.** Les identifiants sont stockés dans un fichier séparé
  (`connectors.json`). Ce fichier, l'état du réseau (`state.json`), le journal des messages
  (`messages.json`) et les copies de fichiers illisibles (`.corrompu`) sont lisibles par vous seul
  (mode 0600 sous Linux). Les écritures sont faites l'une après l'autre, jamais en même temps, et un
  `state.json` illisible ne fait plus perdre les connecteurs. Les positions des appareils, les
  groupes et le journal (qui contient le texte des messages envoyés) sont des données personnelles :
  ils restent sur cet appareil et ne sont envoyés nulle part. Sous Android, le stockage privé de
  l'application est exclu des sauvegardes cloud (`allowBackup` désactivé) et, sous Android 12 et
  plus, du transfert d'un appareil à l'autre (`dataExtractionRules`).
  Les clés Wi-Fi sont masquées dans les exports de configuration OpenWrt.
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

- **Test de débit (local).** Ces tests ne contactent pas Internet : la latence vise la passerelle ou
  un appareil du réseau, iperf3 un appareil du réseau. `ping` et `iperf3` reçoivent une liste
  d'arguments ; la cible doit être une adresse IPv4 écrite en chiffres, le port iperf3 entre 1024
  et 65535, la durée de 1 à 30 s, le nombre de flux de 1 à 8 ; iperf3 est arrêté s'il dépasse la
  durée de 10 s. Le port est sondé (connexion TCP de 900 ms) avant le test. Le client HTTP de test
  ne suit pas les redirections, ne décompresse rien, compte les octets reçus tels quels et s'arrête
  sur un volume ou une durée ; une adresse de serveur de test n'est acceptée que si elle fait au
  plus 200 caractères, sans identifiants, requête ni fragment, avec un chemin
  `[A-Za-z0-9._~/-]` terminé par `/`, en `https`, ou en `http` vers une adresse privée RFC 1918
  seulement (jamais 100.64/10 ni 169.254/16). L'historique garde 500 mesures, dont 100 au plus
  venant d'un navigateur ; une mesure illisible dans `state.json` est ignorée sans toucher au reste.
- **Test de débit vers Internet (Outils → Débit → Cette machine → Internet).** C'est le second
  appel extérieur, et il n'a lieu que lorsque vous appuyez sur « Lancer ». Au premier lancement,
  une boîte d'accord nomme le serveur de test (`speed.cloudflare.com` par défaut, Cloudflare) et
  l'hôte de ping (`1.1.1.1` par défaut), et dit ce qu'ils reçoivent : votre adresse IP publique,
  l'heure, le trafic de test (au plus deux fois le volume du profil : 20, 50 ou 200 Mo) et le
  User-Agent `netconfig` ; aucun identifiant, nom d'appareil ni donnée du réseau. Tant que l'accord
  n'est pas enregistré (`consented` dans `state.json`), aucun paquet n'est envoyé ; un refus ne lance
  rien. Un encart rappelle les deux hôtes et le volume avant chaque test. L'accord se retire dans
  « Réglages », et changer de serveur ou d'hôte de ping le retire aussi : il est redemandé en
  nommant les nouveaux hôtes. Le serveur saisi suit les règles de l'adresse de serveur de test
  ci-dessus (`https`, ou `http` vers une adresse privée seulement) ; l'hôte de ping doit être une
  adresse IPv4 écrite en chiffres (sans zéro en tête, hors 0/8, 127/8, 169.254/16 et 224/3 et
  au-delà), jamais un nom, et passe à `ping` comme dernier argument d'une liste. Si le ping reste
  sans réponse, la latence est mesurée par de petites requêtes `__down?bytes=0` au même serveur. Le
  test peut être arrêté ; une erreur garde ce qui a été mesuré. Rien n'est lancé en démonstration.
- **Page de test locale (port d'écoute temporaire).** C'est la seule fois où netconfig écoute sur
  le réseau, et seulement à votre demande (Outils → Débit → Autre appareil). Ce n'est pas un
  serveur distant : la page s'ouvre sur UNE adresse privée de cette machine (interfaces `docker*`,
  `br-*`, `virbr*`, `veth*` exclues), pour 5, 10 ou 30 minutes, puis se ferme seule ; elle se
  ferme aussi en entrant dans la démo ou en la quittant, et une bannière la signale tant qu'elle est
  ouverte. L'adresse contient un jeton aléatoire de 128 bits (comparé en temps constant) ; sans
  lui, ou avec un en-tête `Host` différent de l'adresse ouverte, la réponse est 404. Seuls les
  clients du réseau local de l'adresse choisie et des sous-réseaux privés (RFC 1918) que vous avez
  déclarés sont servis, les autres reçoivent 403 ; cette liste est montrée avant l'ouverture et
  une plage publique n'y entre jamais. Chaque réponse porte une politique de sécurité stricte
  (`default-src 'none'`, scripts, styles et connexions de même origine seulement, ni cadre ni
  formulaire), `Referrer-Policy: no-referrer`, `Cross-Origin-Resource-Policy: same-origin`,
  `nosniff` et `no-store`, sans en-tête CORS. Limites : connexion inactive fermée après 10 s,
  30 s par requête (passé ce délai la connexion est coupée, même si le client n'envoie plus rien
  ou ne lit plus, et sa place n'est libérée qu'ensuite), 4 requêtes simultanées par client et 8
  en tout, 50 Mo par requête, 1 Go par ouverture ; un résultat fait 4 Ko au plus, 20 par ouverture et 3 par minute et par client. Les
  valeurs reçues sont bornées, la description du navigateur est nettoyée, et le résultat est
  enregistré comme « déclaré par l'appareil » : netconfig ne peut pas vérifier ce qu'un navigateur
  annonce. Rien de ce qui est reçu n'entre dans une commande. La page est servie en HTTP clair
  (pas de certificat possible pour une adresse privée) : le jeton circule en clair et toute
  personne qui observe le réseau local peut le lire pendant que la page est ouverte. Un appareil
  d'un autre VLAN ne l'atteint que si votre routeur fait passer le trafic entre VLAN, ce que
  netconfig ne vérifie pas ; netconfig ne modifie jamais le pare-feu de cette machine ni d'un
  équipement pour l'ouvrir. Sous Android, la page n'a pas été essayée.

## Limites connues

- Les identifiants des connecteurs ne sont **pas chiffrés** sur le disque : toute personne ayant accès
  à votre session peut les lire. Chiffrement par trousseau système prévu (voir `docs/TODO.md`).
- « Accepter un certificat auto-signé » désactive la vérification d'identité pour cet équipement :
  à réserver à un réseau de confiance.
- Le connecteur SSH s'authentifie par mot de passe et attend un compte root (OpenWrt).
- Une AppImage placée dans un dossier où vous ne pouvez pas écrire ne peut pas se remplacer : la
  nouvelle version est alors proposée en téléchargement.
- **Messages.** Un appareil tiers (téléphone, télévision, imprimante…) sans netconfig ni portail
  ne peut pas recevoir de message : il est marqué « Aucun canal », avec la raison. Un message
  affiché est lisible par toute personne devant l'écran ; ne mettez pas d'information sensible.
  Un connecteur SSH en root atteint toutes les sessions graphiques ouvertes sur ce poste. La
  notification de bureau via SSH n'a pas été essayée sur du matériel réel.
- **Carte.** Une position placée à la main sur le fond schématique est approximative ; la
  déclinaison magnétique n'est pas appliquée aux azimuts.
- **Test de débit vers Internet.** Le serveur de test (Cloudflare par défaut) et l'hôte de ping
  voient votre adresse IP publique, l'heure et le volume de test, comme décrit plus haut.
- **Retour à une version antérieure.** Une version plus ancienne ignore les groupes, les positions
  et les mesures, qui disparaissent au premier enregistrement qu'elle fait. Le journal des messages,
  rangé dans un fichier à part, n'est pas touché.
- Ne scannez que des réseaux que vous administrez.

## Signaler une faille

Ouvrez un avis de sécurité privé sur GitHub (onglet *Security* → *Report a vulnerability*),
sans publier les détails dans une issue.
