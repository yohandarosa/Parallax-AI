# Parallax AI · Field guide and data provenance

Offline iOS explorer of the Gaia Catalogue of Nearby Stars (GCNS). Open ParallaxAI.xcodeproj with Xcode 26 or newer. Choose the Parallax AI scheme and an iOS 17+ iPhone simulator. Select your signing team for a physical device.

## Exploring with Parallax AI 0.9

- Drag with one finger to look around the map. Slide two fingers together to pan, spread them to fly forward or pinch inward to pull back. You can pan and zoom at the same time. The **From Sun** readout shows the virtual camera’s distance from the Sun in light-years and kilometers. The selected star has its own distance on its card. Recenter to reset the map. Tap **Explore with AI** to start a continuous journey. The same white button pauses and resumes it. A gesture returns control to you. **Explore from here** pulls back from the selected star or planetary system and flies to a different star. The guide searches for the next destination during the pullback.
- **Settings** stays to the left of the **Parallax AI** title. Tap **×** on the right to close the current object. Inside a system, closing a planet or its host star reveals the orbits. Closing the system returns to the map.
- Tap a cluster or nebula on the map for an untimed visit. Tap **×** to restore the previous map framing.
- Soft haptics mark selections, navigation, settings changes and zoom transitions. Continuous camera motion and automatic visits stay silent.
- The Sky Map panel uses ZeroKit Liquid Glass over the live Gaia field. Tap a host to open its system. Other stars open on their simulated surface when available. Tap anywhere in the sky, including the disc, for a quick pullback. Tap the circled point to reopen it. The sky keeps drifting after manual gestures. On a stellar surface, a short inward pinch (4%) triggers the same 0.32-second pullback as a tap. Lift your fingers before navigating the map. Spread two fingers to fly through the field toward their midpoint. Pinch inward to reverse direction. Travel slows around the starting focus and accelerates farther out, with a signed depth limit of 5,000 pc in each direction. The selected catalog range stays fixed. Use Settings → Recenter map to return if the stars are behind you.
- **Settings → Guide focus** defaults to **Planets** on launch, prioritizing stars with known exoplanets. Choose Adaptive, Distance, Light, Size or Star types for a different focus. During an automatic arrival, the guide tracks the host at its projected Gaia position, centers it, zooms briefly and reveals the orbits followed by the planets. Other stars open in close-up. [TRAPPIST-1 arrival](Media/Parallax-TRAPPIST-1.mp4). The guide continues to the next star without automatically entering a planet portrait. Dragging or pinching takes control without pausing the orbital clock.
- **Settings → AI Inspector** shows scan size, eligible count, candidates scored, scoring time, proposed destination, topic, framing and local feedback. **Clear learned preferences** resets aggregate learning and visit history. The current selection stays open.
- **Novice** shows distances, relative sizes and a short comparison. **Expert** adds technical measurements and offline Gaia/SIMBAD details. Each launch starts with **Map range → All**. You can narrow the range to 10 or 30 pc for the current session. The count on the home screen includes objects outside the viewport.
- **Performance & AI** displays ZeroKit FPS, GPU time (CPU encode time if unavailable), draws, projected and submitted counts, decision time after candidate selection, engine, proposed destination, topic, shot and feedback count. Counts sample projected centers twice per second during active rendering, including points obscured by a surface or UI. When a Hubble photo fills the view, the map submits zero points. Detail level and diagnostics persist across launches.

## From star to system

Tapping a catalog host manually opens its orbital overview directly. Tap the star to enlarge the same Metal photosphere and read its stellar measurements. Tap a planet to inspect it. Tapping the sky in either close-up returns to the moving system. Tapping empty sky in the overview returns to the home map. The 122 systems with no drawable orbit still offer their planet records through the letter controls. Missing paths are never drawn.

For an example of a measured eccentricity, find HD 17156 b in **Systems**. Its simulated separation and speed change as it passes its star. Pinch around any point to inspect inner orbits. The point under your fingers follows their midpoint while planets keep moving. Drag to rotate. Gestures end automatic navigation. From a planet close-up, tap anywhere in the sky or pinch inward below 70% to reveal the full system. Orbital motion continues. Keep pinching to shrink the star and its orbits together down to 24% of the overview scale. The speed readout is the modeled orbital speed in km/s, independent of playback speed. An entire period of the fastest planet takes 18 seconds.

The NASA PSCompPars snapshot provides both a period and orbital size for 1,413 planets. The [NASA fields](https://exoplanetarchive.ipac.caltech.edu/docs/API_PS_columns.html) are pl_orbper, pl_orbsmax and pl_orbeccen. For directly imaged planets the catalog size may represent projected separation, so the app omits the live distance and speed for that method. Of the 1,413 paths, 1,009 use a positive eccentricity and 196 a catalog zero, which can reflect an assumed circular fit. The 208 paths without a point estimate (140 absent and 68 limits) use dashed circular guides. No path is drawn for the other 158 planets.

At each frame, Swift solves [Kepler’s equation](https://ssd.jpl.nasa.gov/planets/approx_pos.html) for the eccentric anomaly. The projected orbit and the Metal shader share the same ellipse basis, with the star at a focus. All orbital distances in a system use the same linear scale. The displayed body sizes, orientation, common orbital plane and initial phases are illustrative. This is a two-body simulation for each planet, with no mutual perturbations or absolute ephemeris.

## How the guide works

[SessionGuide.swift](../App/AI/SessionGuide.swift) builds a local index over all 331,312 GCNS rows off the rendering thread. Each star search scans the full index regardless of map range. It excludes the anchor and visited rows. Up to 11 distinct candidates come from proximity, planetary systems, color and magnitude, profile similarity, spectral family, radius, sparse color–magnitude bins, learned affinity and a randomized starting position. A missing measurement disables that comparison. All unvisited rows remain eligible through the discovery lane. The default engine scores the shortlist with the bundled FunctionGemma LoRA model. Swift combines its scores with contextual preferences, topic variety and field availability. In Adaptive mode 10% of searches favor the discovery lane. The first search uses the closest catalog entry as a reference. A destination outside the map range temporarily expands the draw range.

The guide selects a star each time. Clusters and credited Hubble fields remain accessible on the map. Selecting a planet manually can show a radius or flux comparison with a previously inspected planet when both have sufficient data. Camera gestures take priority and Reduce Motion disables automatic camera transitions.

Personalization runs on device. LinUCB updates an eight-feature linear policy using host status, multiplicity, color, absolute G, log radius, availability of radius and spectral family, and distance. Topic and view preferences use separate Beta priors. Selection, inspecting details, opening a system, manipulating an object, a manual look of at least six seconds and quick exits provide signals. An uninterrupted automatic visit updates session history only. FunctionGemma weights remain frozen. Only aggregate statistics persist in local defaults. No account or network is required. The optional SIMBAD web link opens a browser.

Run `bash Tools/check.sh` for the catalogs, `bash Tools/check-session.sh` for the actual model, session policy and projections, and `bash Training/replay.sh` for the original Swift/PyTorch parity tests. The original model scores predate session ranking.

### Tailles comparées

Les rayons stellaires sont les estimations [Gaia DR3 GSP-Phot](https://gea.esac.esa.int/archive/documentation/GDR3/Data_analysis/chap_cu8par/sec_cu8par_apsis/ssec_cu8par_apsis_gspphot.html), sous hypothèse d’étoile simple. La jointure exacte par `source_id` entre `external.gaiaedr3_gcns_main_1` et `gaiadr3.astrophysical_parameters` donne 125 619 valeurs de `radius_gspphot` sur 331 312 sources. `python3 Tools/radii.py` produit `Data/Radii.bin` dans l’ordre GCNS, avec un Float32 par source et zéro comme marqueur d’absence. On peut passer le CSV TAP en argument. Les rayons planétaires proviennent de PSCompPars et sont disponibles pour 641 des 1 571 planètes retenues. Une valeur absente donne « Size unknown ». Le diamètre des gros plans est illustratif.

## Provenance

### Bundled file index

The [3D pipeline](../README.md#from-gaia-to-3d) uses published Galactic coordinates. This index covers every file under `Data/`. The scientific references identify the source datasets. The compact exports retain only selected columns, so the app cannot cite an individual paper for every planetary measurement.

| File in Data | Origin and processing |
|---|---|
| `GCNS.bin` | [GAVO gcns.main](https://dc.g-vo.org/tableinfo/gcns.main) · [catalog.py](../Tools/catalog.py) · Gaia EDR3 positions and photometry |
| `Astrometry.bin` | The same table · [astrometry.py](../Tools/astrometry.py) · distance percentiles, proper motion, parallax, error, right ascension and declination in GCNS order |
| `Clusters.csv` | [gcns.hyacob](https://dc.g-vo.org/tableinfo/gcns.hyacob) · [query and membership](#visite-guidée) · camera targets use coordinate medians of the matched members |
| `Radii.bin` | [Andrae et al. (2023)](https://doi.org/10.1051/0004-6361/202243462) · [radii.py](../Tools/radii.py) joins Gaia Archive DR3 stellar parameters by ID |
| `SIMBAD.bin` | [CDS / SIMBAD, Wenger et al. (2000)](https://doi.org/10.1051/aas:2000332) · [pinned Parquet mirror](https://huggingface.co/datasets/phanerozoic/SIMBAD/tree/6dcc4f415bc96034a41125031f4460316570a91f) · [simbad.py](../Tools/simbad.py) · [attribution and reuse notes](#sources-et-reproductibilité) |
| `Planets.json` | [NASA Exoplanet Archive PSCompPars](https://doi.org/10.26133/NEA13) · [Christiansen et al. (2025)](https://doi.org/10.3847/PSJ/ade3c2) · [planets.py](../Tools/planets.py) · [filters and derived habitable zones](#sélection-des-données) |
| `Field0.bin`, `Field1.bin`, `Field2.bin`, `Field3.bin` | [Gaia DR3, Vallenari et al. (2023)](https://doi.org/10.1051/0004-6361/202243940) · [GAVO gaia.dr3lite](https://dc.g-vo.org/tableinfo/gaia.dr3lite) · [fields.py](../Tools/fields.py) in Orion, Omega, Butterfly, Ring order |
| `heic0601a.jpg`, `heic0305a.jpg`, `heic0910h.jpg`, `heic1310a.jpg` | [Original images, full credits and license](#photographies-hubble) · [pointings and approximate distances](../App/Catalog/Guide.swift) from ESA/Hubble · [Gaia Web](https://ejtaal.github.io/gaia-web/gaia-web-starfield.html) inspired the visual effect |
| `Parallax.g8`, `NOTICE.txt` | [Google FunctionGemma 270M IT checkpoint](https://huggingface.co/unsloth/functiongemma-270m-it) · [training and export](../Training/README.md) · [modification notice](../Data/NOTICE.txt) · [Gemma terms](https://ai.google.dev/gemma/terms) |

### Gaia acknowledgments

[Gaia Collaboration, Smart et al. (2021), A&A 649, A6](https://doi.org/10.1051/0004-6361/202039498). [Table GAVO gcns.main et définitions](https://dc.g-vo.org/tableinfo/gcns.main). Export TAP du 20 décembre 2026. La sélection GCNS repose sur une distribution de distances. Certaines médianes dépassent 100 pc. Les positions sont celles du catalogue, sans extrapolation temporelle.

This work has made use of data from the European Space Agency (ESA) mission [Gaia](https://www.cosmos.esa.int/gaia), processed by the Gaia Data Processing and Analysis Consortium (DPAC). Funding for the DPAC has been provided by national institutions, in particular the institutions participating in the Gaia Multilateral Agreement.

Les coordonnées médianes X, Y, Z sont en pc. La distance médiane est conservée en kpc, puis multipliée par 1 000 pour l’affichage. La palette BP − RP est illustrative, le blanc signale aussi les couleurs absentes. Le diamètre graphique dépend de la profondeur et de G, avec atténuation en mode complet. Ce rendu ne simule ni les rayons stellaires ni une photométrie depuis la caméra. Une mesure absente reste NaN et apparaît sous forme de tiret.

## Vérification

Depuis la racine du projet, lancer `bash Tools/check.sh` pour contrôler le binaire, les distances, le centrage et la sélection. `bash Tools/build.sh` compile pour le simulateur arm64. Le projet est déjà généré. La régénération facultative utilise `xcodegen generate`.

`python3 Tools/catalog.py` télécharge les huit colonnes et un second extrait des 10 000 sources les plus proches. Pour utiliser les deux exports existants, passer leurs chemins en arguments, catalogue complet en premier. Le script compare les lignes, vérifie les distances et identifiants, trie par distance puis identifiant et écrit Data/GCNS.bin. Chaque entrée little-endian contient un UInt64, sept Float32 dans l’ordre de la requête, puis quatre octets de remplissage. L’application vérifie l’empreinte au chargement. Inspecter tout changement de données avant de mettre à jour l’empreinte dans Stars.swift.

- SHA-256 CSV complet `b9c1db35be2f3ab54d3e9a5c4ce3b97fe211716df8005cfed2dce0b5021e4284`
- SHA-256 CSV proche `e76b81c9a777b0e06929293d855f18601d75d9e35fed6c931d67551210b8d676`
- SHA-256 binaire `9f63ffb39f779de171239c9b174d014aebeaa54415bb0e781163eb5d5d0cdcfc`

## Rendu

[ZeroKit](https://github.com/OskarGroth/ZeroKit) par Oskar Groth / Cindori, licence MIT dans Vendor/ZeroKit/LICENSE et dans l’application. Sources Core et iOS issues de main le 20 décembre 2026. Le rappel customBackdrop dessine les points Metal avant les passes verre et texte. Le canevas accepte aussi les pincements indirects du trackpad signalés par UIKit avec zéro contact. Les pincements tactiles restent limités aux deux points dans la zone de la carte. Une ZeroKitIOSCanvasView gère les gestes et l’interface. Inspiration [Gaia Web](https://ejtaal.github.io/gaia-web/).

## Guide embarqué · moteurs et données

Par défaut, **Parallax AI · LoRA** classe les actions autorisées avec une adaptation de FunctionGemma 270M IT embarquée dans le bundle. Le modèle fonctionne hors ligne avec Swift et Accelerate. Pour comparer les moteurs, ouvrir Settings et toucher Guide. Apple Intelligence requiert le modèle système disponible. Le troisième choix conserve le classement numérique Swift. Le moteur revient à Parallax AI au lancement.

Le bouton blanc lance la découverte continue. Le volet **Settings → AI Inspector** détaille le classement et les préférences apprises sur cet appareil.

[Entraînement, tests et limites](../Training/README.md)

La métrique de similarité additionne le carré de l’écart de couleur et celui de l’écart de magnitude absolue divisé par 16. Cette dernière magnitude est dérivée de G et de la distance médiane sans correction de l’extinction. La similarité ne démontre ni type spectral ni lien physique.

Le moteur **Local rules** permet de comparer le classement numérique. Si Apple Intelligence est sélectionné et disponible, le modèle système propose un candidat et un cadrage parmi les choix autorisés. Swift calcule les valeurs affichées et tient compte des préférences. En cas d’indisponibilité, le guide revient au classement local. La recherche facultative SIMBAD ouvre le navigateur système et lui transmet l’identifiant public sélectionné.

## Visite guidée

Les deux amas et les quatre champs Hubble sont accessibles par les repères de la carte. Le toucher ou le pincement sur une image permet de la parcourir librement.

[GCNS hyacob](https://dc.g-vo.org/tableinfo/gcns.hyacob) fournit les identifiants des membres probables. Export GAVO TAP du 20 décembre 2026, requête `SELECT source_id,name,c_cluster,dist_cluster FROM gcns.hyacob`. Les 920 sources des Hyades et 212 de Coma Berenices sont déjà dans le GCNS. Le moteur atténue les autres points. La caméra utilise la médiane de chaque axe des candidats. Le nombre de membres inclut ceux hors champ.

## Photographies Hubble

Les photos sont indépendantes du GCNS. Sur la carte, les aperçus agrandis suivent la projection des pointages ICRS convertis dans le repère galactique. Les distances indicatives proviennent du champ Distance des pages ESA/Hubble, dans l’ordre 1 400, 5 500, 4 000 et 2 500 a.l. Elles sont arrondies et peuvent différer des estimations plus récentes. Les repères se masquent en cas de superposition. Un toucher sur une nébuleuse anime le passage de la carte au champ local, sans modéliser le trajet interstellaire entre les deux échelles.

Le [rendu de Gaia Web](https://github.com/ejtaal/gaia-web/blob/HEAD/gaia-web-starfield.html#L544-L650) inspire les trois surfaces Metal. La luminance lissée de la photo module leur écart. Masque progressif, transparence, flou et déplacement de caméra créent le relief. Le geste horizontal modifie le point de vue sur un arc limité. Le pincement règle le zoom. Les photos ne mesurent aucune profondeur physique du gaz. La carte s’estompe en 0,55 seconde à l’ouverture du cliché. Les étoiles visibles ensuite font partie de la photo originale. Les extraits DR3 sont conservés pour les vérifications hors ligne, sans ajout de points au rendu.

Versions écran embarquées. Licence [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) selon les [conditions ESA/Hubble](https://esahubble.org/copyright/). Crédits affichés avec les photos.

- [Orion · heic0601a](https://esahubble.org/images/heic0601a/) — NASA, ESA, M. Robberto (Space Telescope Science Institute/ESA) and the Hubble Space Telescope Orion Treasury Project Team
- [Oméga · heic0305a](https://esahubble.org/images/heic0305a/) — European Space Agency, NASA, and J. Hester (Arizona State University)
- [Papillon · heic0910h](https://esahubble.org/images/heic0910h/) — NASA, ESA and the Hubble SM4 ERO Team
- [Anneau · heic1310a](https://esahubble.org/images/heic1310a/) — NASA, ESA, and C. Robert O’Dell (Vanderbilt University).


## Astrométrie et champs locaux

Le chevron de la carte d’une source ouvre sa fiche. La distance médiane GCNS (dist_50) et les centiles 16 et 84 sont convertis de kpc en années-lumière avec 1 pc ≈ 3,261563777 a.l. Le mouvement propre total est la norme des composantes pmra et pmdec. Les décimales d’affichage ne garantissent pas la précision de la mesure. La recherche SIMBAD par identifiant Gaia DR3 peut ne renvoyer aucune correspondance.

- Après la construction de GCNS.bin, lancer `python3 Tools/astrometry.py`. Un CSV GAVO local peut être fourni en argument. La jointure 1 à 1 par source_id produit Astrometry.bin dans le même ordre que le catalogue. Le chargement contrôle les deux empreintes.
- `python3 Tools/fields.py` reproduit les requêtes [GAVO gaia.dr3lite](https://dc.g-vo.org/tableinfo/gaia.dr3lite) et les projections. Un dossier contenant ParallaxField0.csv et ParallaxDeep1.csv à ParallaxDeep3.csv peut être fourni en argument. La limite est G < 17 sur le grand champ d’Orion et G < 21 sur les trois petits champs. Les 42 353 entrées correspondent respectivement à 2 265, 11 630, 21 652 et 6 806 directions. Elles sont exclues des décomptes GCNS et du guide.
- Les scripts d’import vérifient les identifiants uniques, les effectifs et les bornes. Les champs sont stockés sous la forme de quatre Float32 (x, y, G, BP−RP), un UInt64 (identifiant) et huit octets de remplissage.


## Désignations et classifications hors ligne

L’index indépendant Data/SIMBAD.bin (18 569 150 octets) associe au catalogue local les identifiants littéraux Gaia DR3 de la table ident. La jointure passe ensuite par ident.oidref et basic.oid. Aucun rapprochement sur les coordonnées, le nom ou un identifiant DR2. Deux sources partageant un même objet ont été écartées. Le nom affiché privilégie un alias NAME lorsqu’il existe, sinon la désignation principale. Un alias ne garantit pas un nom officiel de l’UAI. Les espaces successifs sont normalisés pour l’affichage. Les traductions de types reprennent les catégories de otypedef, y compris le statut de candidat. Le type spectral et sa référence bibliographique proviennent de basic.sp_type et basic.sp_bibcode. Les mesures de la carte restent celles de Gaia.

- 268 824 objets identifiés sur 331 312 sources, dont les 8 703 à 30 pc ou moins.
- 338 sources avec au moins un alias NAME, 72 051 avec type spectral et 67 485 avec référence spectrale.
- 62 488 sources sans association unique restent identifiées par Gaia. Un tiret indique un type spectral non renseigné.

L’index est trié par identifiant Gaia UInt64. Après l’en-tête SIM1 et le nombre d’entrées UInt32, chaque entrée contient la clé et deux offsets UInt32 dans le bloc texte UTF-8. Les entiers sont little-endian. Seule la ligne demandée est décodée. Le code contrôle l’empreinte au chargement.

### Sources et reproductibilité

This research has made use of the SIMBAD database, operated at CDS, Strasbourg, France.

CDS/SIMBAD, [Wenger et al. (2000)](https://doi.org/10.1051/aas:2000332). [Copie Parquet phanerozoic/SIMBAD](https://huggingface.co/datasets/phanerozoic/SIMBAD/tree/6dcc4f415bc96034a41125031f4460316570a91f) extraite du miroir CfA le 28 octobre 2026. La base dérivée SIMBAD.bin est fournie sous [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/), avec son script de transformation. Avant diffusion, vérifier les [conditions du CDS](https://cds.unistra.fr/legals/) et les mentions de licence de la copie.

Pour reconstruire avec Python 3.11+ et PyArrow 26, lancer `python3 Tools/simbad.py` depuis la racine du projet. Le premier lancement télécharge uniquement les trois fichiers Parquet (~1,47 Go) dans .build/simbad. Pour réutiliser les fichiers téléchargés, passer leur dossier en argument, par exemple `python3 Tools/simbad.py ~/Downloads`. Le script contrôle les empreintes des trois tables. En cas de mise à jour, vérifier les comptes, les exemples et les empreintes avant modification du lecteur Swift et des tests. L’application n’embarque que l’extrait indexé. Vérification avec `bash Tools/check.sh`.

## Surfaces procédurales · version 0.5

Toucher une étoile sans planète répertoriée centre sa position Gaia puis agrandit sa surface simulée. Glisser pour tourner la sphère, pincer pour zoomer ou toucher le disque ou le ciel autour pour revenir rapidement à la carte. Toucher le cercle de sélection pour revenir à la surface. Réduire les animations dans iOS désactive les mouvements automatiques de la sphère.

Le choix **Star types** favorise les sources disposant d’un type spectral dans SIMBAD.

Les types SIMBAD simples O, B, A, F, G, K et M orientent la palette. Certains préfixes de naines sont reconnus. Une notation ambiguë, une naine blanche ou l’absence de type conduit à utiliser BP−RP si disponible, sinon une teinte neutre. Les naines blanches utilisent une texture plus lisse. Les couleurs sont stylisées et les rayons d’affichage ne sont pas à l’échelle. Le bruit volumique propre à chaque identifiant, les taches, la granulation, la rotation, les arches et la couronne sont des effets visuels. Aucune mesure de surface, de température ou d’activité magnétique n’est ajoutée aux fiches. Le shader est exécuté par Metal dans la même vue ZeroKit, sans photo ni téléchargement.

Références visuelles et terminologie — [classification stellaire NASA](https://science.nasa.gov/universe/glossary/), [bord solaire](https://science.nasa.gov/image-article/apod-2003-july-29-orange-sun-simmering/) et [protubérances](https://science.nasa.gov/image-article/apod-2022-june-24-filaprom-on-the-western-limb/).

## Exoplanètes · version 0.6

Toucher une étoile hôte ouvre directement son système. Un second toucher sur son disque montre la fiche stellaire. Toucher le ciel pour revenir aux orbites, puis une zone vide pour rejoindre la carte. En mode manuel, **Systems** donne accès au catalogue complet par distance ou par nom, indépendamment du filtre de la carte. Faire glisser le curseur pour se déplacer rapidement.

Dans le système, toucher une planète ou sa lettre, glisser pour pivoter et pincer pour zoomer. En mode Expert, la fiche donne la période en jours, le demi-grand axe a en unités astronomiques, le rayon et le flux incident rapportés à la Terre. Le tiret indique une valeur absente ou écartée. La date est l’année de découverte selon la NASA. Les données composites peuvent provenir de publications différentes.

### Sélection des données

Source du 20 décembre 2026, [NASA Exoplanet Archive, PSCompPars](https://exoplanetarchive.ipac.caltech.edu/docs/pscp_about.html), [définition des colonnes](https://exoplanetarchive.ipac.caltech.edu/docs/API_PS_columns.html), [valeurs calculées](https://exoplanetarchive.ipac.caltech.edu/docs/pscp_calc.html). Les fiches sont stockées dans Data/Planets.json. Aucune requête au lancement. Les données SIMBAD ne servent pas à établir les correspondances planétaires.

- 6 129 lignes avec identifiant Gaia DR3, dont 1 612 avec identifiant numérique identique à une entrée du GCNS EDR3. Ni correspondance par nom ni approximation spatiale.
- Deux lignes ambiguës pour les composantes de HD 41004, 33 confirmations contestées et six autres orbites circumbinaires exclues. Les catégories sont appliquées dans cet ordre. Il reste 1 571 planètes distinctes, 1 070 sources. Cet extrait ne prétend pas couvrir toutes les étoiles hôtes.
- Les limites à sens unique sont exclues, ainsi que les rayons signalés comme calculés par la NASA ou sans référence. Aucun flux arrondi à zéro n’est utilisé. Les paramètres composites peuvent inclure des valeurs dérivées.
- 1 413 trajectoires utilisent une période et un demi-grand axe. Les 158 autres fiches restent accessibles sans dessiner d’orbite. Dans chaque système, la période la plus courte dure 18 secondes et les vitesses relatives suivent les périodes publiées. Le rendu utilise une échelle linéaire commune. Les excentricités NASA sont intégrées pour 1 205 trajectoires. Les 208 autres sont des cercles indicatifs en pointillés. Les phases initiales, inclinaisons, tailles, éclairages, rotations et surfaces sont illustratifs. Il ne s’agit pas d’éphémérides ou de photographies.
- L’anneau vert montre la partie visible de la zone habitable théorique pour une planète de masse terrestre, suivant [Kopparapu et al. 2014, table 1](https://arxiv.org/abs/1404.5292). Limites par emballement de l’effet de serre et effet de serre maximal. Distance en ua égale à la racine carrée de la luminosité en unités solaires divisée par le flux effectif. Même projection que les orbites. Critères d’affichage conservateurs avec température entre 2 600 et 7 200 K, log g entre 4 et 5,6 et paramètres stellaires concordants. TRAPPIST-1 reste hors domaine à 2 566 K. Cette estimation n’établit ni eau, ni atmosphère, ni habitabilité.
- Quand deux planètes visitées ont des mesures de rayon et de flux exploitables, le guide peut les comparer en tenant compte des préférences locales.

La requête exacte est dans Tools/planets.py. Pour reconstruire l’extrait, lancer `python3 Tools/planets.py chemin/vers/export.csv`. Sans argument, le script réutilise la copie de travail ou interroge TAP. L’archive évolue, vérifier tout changement de version avant mise à jour des contrôles. SHA-256 du CSV d’origine en UTF-8 avec fins de ligne LF, `e18858e82d25a3eef6077991f3984794ee9a2c5af3c1113da32429f7815dcd9f`. Tests avec `bash Tools/check.sh`.

This research has made use of the NASA Exoplanet Archive, which is operated by the California Institute of Technology, under contract with the National Aeronautics and Space Administration under the Exoplanet Exploration Program.

Le filtre de la carte s’élargit temporairement si la cible est hors de portée. La source centrale est masquée pour éviter de superposer son point au globe.
