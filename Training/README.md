# Parallax AI · Guide embarqué

Depuis la version 0.9, le classement final tient aussi compte de la session et des mesures disponibles. Voir [SessionGuide.swift](../App/AI/SessionGuide.swift). Les résultats ci-dessous évaluent uniquement le modèle de base et son adaptation LoRA avant cette personnalisation.

Le guide choisit une action parmi des possibilités calculées par Swift. Il ne peut produire ni identifiant arbitraire, ni texte, ni mesure astronomique. Les positions et la photométrie viennent de Gaia GCNS, les identifications et types de SIMBAD, les paramètres planétaires de NASA Exoplanet Archive. Le [README du projet](../README.md) décrit les catalogues, les crédits et les limites des simulations.

Le bouton **Explore with AI** lance la navigation. Le classement en production combine les scores du modèle, la politique locale et les mesures disponibles. Les scénarios planétaires du jeu de test évaluent une tâche de comparaison historique. Le mode automatique actuel choisit des étoiles et révèle les orbites des systèmes hôtes.

Le réglage **Settings → Guide** change de moteur pour la session. Si le moteur ne fournit aucun score exploitable, le classement local reste disponible.

## Ce qui a été entraîné

- Base [FunctionGemma 270M IT](https://huggingface.co/unsloth/functiongemma-270m-it) de Google, checkpoint BF16, 268 098 176 paramètres. Empreinte SHA-256 du fichier source `af4f8a7c4c5eb82291759fd828720c7bcfcb92a5274556d13dde3caccf5f427b`.
- Chaque action devient une séquence de huit tokens. Les classes de distance, de contraste, de qualité et de répétition sont définies dans [GuideFeatures.swift](../App/AI/GuideFeatures.swift). Le score est la différence des logits Yes et No à la dernière position. Le modèle ne voit aucun nom propre ou identifiant de catalogue.
- Quantification symétrique int8 par ligne des projections gelées. Calcul FP32. Mise en cache des activations gelées de la dernière couche pour l’entraînement. Les gradients portent uniquement sur les deux matrices LoRA de la projection descendante du dernier MLP, couche 17, rang 8, alpha 16. Cela représente 21 504 paramètres et un [adaptateur](Artifacts/Parallax-r8.safetensors) de 86 336 octets au format propre au script.
- Optimisation AdamW, 20 époques, lots de 128, taux 0,002. La perte combine 70 % de distribution des préférences et 30 % de cible unique. Le meilleur point de contrôle est sélectionné sur la validation.
- Fusion de l’adaptateur puis nouvelle quantification de la projection modifiée. Les 18 couches restent actives. L’export conserve 22 entrées de vocabulaire et une tête binaire. [GuideModel.swift](../App/AI/GuideModel.swift) exécute le réseau complet pour ces entrées avec Accelerate sur CPU dans un acteur séparé. Le fichier Parallax.g8 pèse 101 066 848 octets. Les exemples et scores de test restent hors du bundle.

## Données et limites

[Parallax-Dataset.zip](Artifacts/Parallax-Dataset.zip) contient 9 600 exemples d’entraînement, 1 200 de validation et 1 200 de test, répartis à parts égales entre étoiles et exoplanètes. Les mesures sont réelles. Les situations de navigation, l’action précédente et les préférences sont construites par [Dataset.swift](Dataset.swift). Le score de référence favorise par exemple la variété, un voisin proche ou la similarité sur une mesure planétaire accompagnée d’un contraste sur l’autre. Aucun utilisateur n’a annoté ces choix.

Les identifiants Gaia des points de départ et des candidats sont disjoints entre les trois ensembles, avec respectivement 5 612, 701 et 718 identifiants. Les sept hôtes admissibles à la visite planétaire sont réservés au groupe de test. L’échantillonnage stellaire part des 20 000 premières entrées GCNS de l’application. Les exemples planétaires comparent trois destinations et deux mesures par destination, alors que le nombre de destinations varie pendant la visite. La discrétisation produit 1 030 séquences distinctes. Sur les 720 séquences du test, 535 apparaissent aussi à l’entraînement. Ces scores évaluent la reproduction des préférences encodées sur d’autres objets. Ils ne mesurent ni la satisfaction des visiteurs ni une compétence générale en astronomie.

## Évaluation

Accord du premier choix avec la référence sur 600 décisions par domaine. Les règles historiques choisissaient une destination planétaire sans choisir la mesure.

| Critère | Règles historiques | Base int8 | LoRA avant fusion | LoRA déployé |
|---|---:|---:|---:|---:|
| Action stellaire | 69,8 % | 37,8 % | 75,3 % | 74,7 % |
| Planète seule | 49,0 % | 51,0 % | 66,0 % | 66,0 % |
| Planète et mesure | — | 21,5 % | 61,3 % | 61,3 % |

[Mesures](Artifacts/metrics.json) · [Entraînement](Artifacts/training.log) · [Parité Swift et PyTorch](Artifacts/parity.log)

Les deux implémentations ont fait les mêmes 1 200 choix. L’écart absolu maximal sur 720 scores est de 0,000237 après arrondi. Sur ce Mac, les 120 lots de six actions ont pris 29,8 ms en médiane et 30,5 ms au 95e centile, hors chargement. Une seconde exécution de l’entraînement depuis l’archive a produit un fichier g8 et des scores de référence identiques octet par octet. La démo fonctionne sur simulateur iOS 27.2. Les performances sur iPhone physique restent à mesurer.

### Comparaison exploratoire avec Apple Intelligence

[Journal des 40 décisions](Artifacts/comparison.txt) obtenu avec la cible macOS Release dans Xcode, en prenant une ligne sur 30 de chaque groupe de test. Le critère commun est la destination. Apple a répondu aux 40 requêtes. Le guide Apple utilise les instructions et les schémas de l’app. Parallax AI a été entraîné sur les critères éditoriaux du test et dispose de caractéristiques calculées spécifiquement pour cette tâche. Les moteurs reçoivent les mêmes destinations, sous des représentations différentes. Les temps Apple comprennent la création d’une session et la génération structurée. Les temps LoRA couvrent le calcul des scores à partir des entrées encodées, modèle chargé. Ce petit essai ne permet pas de classer les modèles en général.

| Cas | Apple | Règles | Parallax AI | Médiane Apple | Médiane Parallax AI |
|---|---:|---:|---:|---:|---:|
| Étoiles | 3/20 | 13/20 | 17/20 | 640 ms | 24 ms |
| Planètes | 3/20 | 11/20 | 15/20 | 476 ms | 35 ms |

## Reproduire depuis la racine du projet

Pour vérifier l’export livré sur Mac avec Xcode, exécuter `bash Training/replay.sh`. Le script utilise uniquement l’archive, les sorties de référence et le modèle embarqué. Aucun téléchargement.

Pour le comparatif, exécuter `bash Training/dataset.sh` puis ouvrir `Training/ParallaxBenchmark.xcodeproj` dans Xcode, choisir My Mac et lancer le schéma ParallaxBenchmark avec Apple Intelligence disponible. Le résultat est écrit dans `.build/gemma/comparison.txt`. La variante en ligne de commande `bash Training/compare.sh` peut rencontrer l’erreur ModelManager 1008 dans un environnement restreint.

Pour réentraîner, utiliser Python 3.13 avec torch 2.10.0, transformers 5.3.0, safetensors 0.8.0 et numpy 2.2.6. Placer le fichier model.safetensors du checkpoint indiqué plus haut dans `.build/gemma/base/`. Le script valide son empreinte et la configuration. Les commandes suivantes laissent le modèle livré intact.

```bash
bash Training/dataset.sh
cp Training/config.json .build/gemma/base/config.json
python3 Training/train.py
shasum -a 256 .build/gemma/Parallax.g8 Data/Parallax.g8
bash Training/parity.sh
```

La commande parity compare les nouvelles références au fichier dans Data. En cas de modification volontaire du modèle, mettre à jour ensemble le fichier de déploiement, son empreinte dans GuideModel.swift et les références, puis rejouer les contrôles. Les artefacts sont locaux. Avant toute redistribution consulter les [conditions de Gemma](https://ai.google.dev/gemma/terms) et les crédits des catalogues. La notice de modification figure dans [NOTICE.txt](../Data/NOTICE.txt).
