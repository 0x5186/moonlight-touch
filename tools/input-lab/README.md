# Input Lab — tests anti-cheat hors ligne

Cette branche contient **uniquement un laboratoire de test**, pas une modification des commandes de Moonlight. Elle ne contient pas de module de triche intégré à un IPA. Le dépôt étant public, ne pas intégrer ce laboratoire à la branche de distribution.

## 1. Générer les traces

Depuis le dossier racine du dépôt, avec Python 3 (bibliothèque standard uniquement) :

```sh
python3 tools/input-lab/generate_fixtures.py --self-test
python3 tools/input-lab/generate_fixtures.py
```

Les huit fichiers JSON sont créés dans `input-lab-fixtures/`. Ils contiennent les valeurs normalisées des deux sticks et des gâchettes, un horodatage et le nom du scénario. Aucun programme ne pilote la manette système ni ne transmet les données à Moonlight.

| Fichier | Scénario |
| --- | --- |
| idle | Neutre, contrôle négatif |
| drift | Décalage constant, contrôle de faux positifs |
| manual_reference | Exemple synthétique non périodique, pas une capture humaine |
| right_circle | Cercle du stick droit |
| right_diamond | Losange du stick droit |
| right_alternating | Va-et-vient du stick droit |
| left_alternating | Impulsions latérales du stick gauche |
| combined | Les deux motifs simultanés |

Les scénarios périodiques comprennent un segment au repos, une phase LT, une phase LT+RT puis un retour au neutre. L'amplitude et la fréquence sont des paramètres **de génération de données** pour la couverture des tests, pas des réglages de triche. Aucun résultat n'établit à lui seul qu'un joueur triche.

## 2. Rejouer dans Unity (facultatif)

Cet outil vise Unity avec le package Input System et le symbole `ENABLE_INPUT_SYSTEM`. Il ne s'exécute que dans l'éditeur et n'est pas inclus dans un build joueur.

1. Déconnecter le projet de toute partie multijoueur et de tout service réseau. Créer une scène locale de test appelée exactement `InputLab`, contenant les composants de jeu à tester et une cible d'entraînement.
2. Copier `tools/input-lab/Unity/InputLabReplay.cs` dans le dossier `Assets/Editor/` du projet Unity (le créer si nécessaire).
3. Dans l'éditeur, ouvrir **Tools > Input Lab > Offline Replay**, charger un JSON, puis démarrer le Play Mode de la scène InputLab.
4. Confirmer le caractère hors ligne, cliquer sur **Play once**. L'outil crée une manette virtuelle **interne au système d'entrée Unity** ; il ne crée pas de périphérique Windows et ne contrôle pas un jeu extérieur.
5. Le lecteur retire la manette après le test ou lorsqu'on quitte le Play Mode. Si le PlayerInput du projet est verrouillé sur une manette physique, il faut lui associer le périphérique de test dans la scène locale. Les projets utilisant uniquement l'ancien Input Manager peuvent utiliser les JSON directement dans leurs tests de logique.

Le lecteur vérifie le nom de scène et exige une confirmation explicite, mais il ne peut pas vérifier l'état réseau de votre jeu. Ne le lancer que dans un projet/scène réellement déconnecté. Ne jamais le distribuer dans une version de production.

La cadence de replay dépend de celle de l'éditeur : plusieurs événements peuvent arriver pendant la même frame. Pour une régression déterministe de l'anti-cheat, préférer appeler le détecteur directement avec chaque échantillon JSON et son timestamp.

## 3. Comparer les résultats

Enregistrer, pour chaque scénario, la décision du détecteur, le nombre de faux positifs et l'état d'activation de l'aim assist. Ajouter ensuite de véritables captures de manettes physiques et de commandes tactiles pour mesurer les faux positifs en conditions réelles. Un motif répétitif ne constitue pas, isolément, une preuve de triche.
