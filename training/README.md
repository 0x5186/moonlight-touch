# Neural — expérience de reconnaissance hors partie

**Nouveau :** [entraînement YOLO11n et export Core ML sur Windows (WSL)](README-CoreML.md).

Ce document décrit l’ancienne expérience CPU reproductible de classification de **crops déjà annotés**. Il ne contient pas de détecteur d'objets, de modèle exporté vers iOS, de commande de manette ou de traitement de flux Moonlight. Il ne peut pas localiser un personnage dans une image entière. Son objet est de comparer des zones annotées à des zones de décor dans des données autorisées, et de quantifier la différence de performance sur des scènes distinctes.

## Windows (PowerShell)

Depuis la racine du dépôt cloné sur la branche `moonlight-neural` :

```powershell
py -m venv training\.venv
training\.venv\Scripts\python.exe -m pip install -r training\requirements.txt
New-Item -ItemType Directory -Force training\data
```

Place un export COCO ZIP de **tes données autorisées** dans `training/data/dataset.zip`. Le ZIP doit contenir `train/_annotations.coco.json`, `valid/_annotations.coco.json`, `test/_annotations.coco.json` et les images correspondantes dans chaque dossier. Le programme ouvre l'archive en lecture seule et ne l'extrait pas.

```powershell
training\.venv\Scripts\python.exe training\offline_experiment.py training\data\dataset.zip --category humanoid
```

`--category` doit être le nom exact de la classe que tu as annotée (insensible à la casse). Le résultat est imprimé en JSON. Pour utiliser un nouveau dataset, remplace le ZIP local et relance la même commande. Tu peux conserver plusieurs ZIP en leur donnant des noms différents et passer le fichier souhaité en argument. `training/data/` est ignoré par Git : ne publie pas les captures de jeux tiers ou les données dont tu n'as pas les droits dans un dépôt public.

## Méthode et limites

- Un exemple positif est un rectangle **déjà annoté**. Un exemple négatif est une zone de taille comparable sans intersection avec une annotation. Une zone non annotée peut tout de même contenir une forme d'intérêt : ce n'est pas une vérité terrain vérifiée.
- Des histogrammes de gradients normalisés alimentent un petit réseau MLP de 48 et 16 neurones cachés. Le scaler est ajusté uniquement à l'entraînement.
- Les groupes COCO fournis servent à un premier test. Lorsque les fichiers portent des noms de frames d'un même enregistrement suivant le format capturé par l'export, le script ajoute une expérience chronologique : les variantes d'une même image restent groupées et les dernières frames originales sont réservées au test. Elle ne remplace pas un test sur un enregistrement vraiment indépendant.
- Les scores concernent les crops et ne mesurent ni la localisation sur une image entière, ni la précision de la visée, ni la performance sur un autre jeu.
- Aucune image, annotation ou pondération entraînée n'est publiée par le script. Les expériences s'exécutent en local, sans serveur d'inférence.

Pour le jeu de l'utilisateur, viser quelques scènes indépendantes, des personnages de poses et tailles variées et des images négatives. Évaluer sur des séquences différentes de celles de l'entraînement.
