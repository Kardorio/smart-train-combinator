# Smart Train Combinator

Mod Factorio (Lua, **2.1 uniquement** depuis la 1.8.0). Un combinateur de gare qui
valide le tampon **dédié de chaque wagon** individuellement, au lieu de mettre tout
le stockage de la gare dans le même pot.

## Deux modules, trois modes

- **MAIN** (`smart-train-combinator`) — une ressource suivie, validation par wagon.
- **MULTI** (`stc-multi`) — jusqu'à 10 ressources, renomme la gare pour en réclamer
  une seule à la fois. Depuis la 1.9.0 il réclame **le tampon le plus vide**, pas le
  premier arrivé (plus de FIFO), et gèle son choix tant qu'un train est en route.
- **Sondes** : `stc2-buffer-probe` (générique, tampon partagé) et `stc-typed-probe`
  (fixée à une ressource, tampon indépendant). Une sonde par wagon. Les deux types
  ne se mélangent pas sur un même module.

## Découpage du runtime et limite des 200 locales

Depuis la 1.11.0, le runtime est découpé (une dépendance à sens unique, aucun cycle) :

| Fichier | Rôle | Locales top-level |
| --- | --- | --- |
| `scripts/constants.lua` | noms d'entités, enums, noms d'éléments GUI | ~82 |
| `scripts/categories.lua` | catégories custom (`CAT`) | ~4 |
| `scripts/core.lua` | état, parcours des fils, évaluation, dispatch, nommage — **aucune GUI** | ~72 |
| `scripts/gui.lua` | fenêtres du module, moniteur, vue d'ensemble, éditeur de catégorie (`CATG`) | ~137 |
| `control.lua` | enregistrement des événements, interface remote, commandes | ~110 |

Chaque fichier importe ce qu'il utilise par une locale par nom
(`local X = C.X`) et exporte par sa table `return { … }` : un nom ajouté à un
module doit être ajouté à son `return` pour être visible ailleurs.

`MAXVARS = 200` reste une limite du **compilateur Lua** par fichier : dépasser =
`too many local variables (limit is 200) in main function`, le mod ne charge plus.
`gui.lua` est le plus chargé ; y regrouper les nouveaux helpers dans une table
(`CATG`, `M`, `BUF` dans le cœur) plutôt que d'ajouter des `local function`.

Contrôle rapide d'un nom oublié lors d'un déplacement de code : lister les
globales lues par chaque fichier (`luac -p -l -l f.lua | grep ETTABUP.*_ENV`) ;
tout autre nom que les globales Factorio/Lua est une locale manquante.

## Catégories custom

Une catégorie (`storage.categories`, par force) regroupe des ressources
interchangeables sous un même nom de gare `[virtual-signal=stc2-category][icône]…`.
L'**icône est l'identité** (unique par force) ; l'id interne ne sort jamais de la
partie : plans et copier-coller transportent la catégorie par valeur
(`CAT.snapshot`) et la retrouvent ou la recréent par icône (`CAT.resolve`).

- Un module simple suit **soit** un objet, **soit** une catégorie (`state.cat_mode`,
  interrupteur « Suivi ») ; basculer efface l'autre choix.
- La catégorie porte ses **membres** (`c.members`, au moins un) : un chargement
  compte les membres présents, en piles, par les signaux de la sonde
  (`BUF.cat_stock`) et part quand ils remplissent un wagon, mélangés.
- Déchargement + catégorie : lit les **emplacements libres** des coffres
  (`count_empty_stacks`, pas les signaux) ; un fluide exige une cuve vide.
- MULTI : seulement via une sonde typée fixée à la catégorie (clé
  `category:<id>` dans le dispatch, `per_good[].key`).
- Jamais combinée au marqueur de stockage.

Le banc (`bench/stc-bench`) contient des quais catégorie (charbon et bois pour
« Fuel », un demandeur et un MULTI typé) : le journal de `measure` doit montrer
des arrivées sur `unload category:fuel` et `typed … <- category`.

## Vérifier avant de livrer

**La compilation Lua ne suffit pas.** Deux familles de bugs passent au travers :

1. **Les `style_mods` GUI** — `vertical_spacing`/`horizontal_spacing` ne vont que
   sur un `flow` ou une `table`, jamais sur un `frame` (crash flib au chargement).
2. **Les booléens** — `nil and x` retourne `nil` en Lua, pas `false`, et une
   propriété GUI comme `visible` exige un booléen (`bool expected, got nil`).
   Utilise `not not (...)` quand la source peut être nil (préférence joueur non
   initialisée, champ de table absent).

D'où la règle du socle : chargement en jeu obligatoire avant de livrer
(`./build.sh link`, console Factorio ouverte).

## Styles GUI : data stage obligatoire

Les couleurs de lignes et le cadre d'une `table` **ne sont pas exposés sur
`LuaStyle`** au runtime (seuls `cell_padding` et `column_alignments` le sont). Tout
style de ce genre va dans `prototypes/styles.lua`, requis depuis `data.lua`.

Le moniteur utilise `stc2_grid_table` : `parent = "bordered_table"` +
`odd_row_graphical_set`, le motif des tables du gestionnaire de mods vanilla.

**`build.sh` fonctionne en allowlist** (`CONTENTS`) : tout nouveau dossier doit y
être ajouté, sinon le zip publié plante sur un `require` absent alors que le dev en
symlink fonctionne.

## Banc de performance (`bench/`)

`bench/stc-bench/` est un mod de dev, jamais publié (hors de l'allowlist de
`build.sh`) : il construit `LOOPS` boucles ferroviaires à sens unique (6 par
défaut, soit 180 gares et 90 trains). Chaque boucle porte un quai par cas de
figure (`BAYS`) : module simple en chargement/déchargement d'objets ou de fluides,
à 1 ou 2 wagons, MULTI à tampon partagé, MULTI à sondes typées, catégories, deux gares sur un même module
(`share`, acier), vapeur à 500 et 165 °C (paires + MULTI typé), trains à une ou
deux locomotives. Les rails sont posés avec `LuaRailEnd.get_rail_extensions` (la
géométrie du planificateur), jamais à des positions codées en dur. Chaque train
démarre garé dans son quai de chargement : un train n'attend jamais sur la voie.

`bench/run.sh create` génère la sauvegarde, `bench/run.sh measure` lance un
benchmark headless dans un dossier isolé (`bench/.work/`, jamais `~/.factorio`)
et résume `scriptUpdate` et les ticks au-delà de 16,7 ms ; le journal donne les
arrivées par type de quai, pour vérifier que tous les cas tournent. Les mesures
varient d'environ 15 % d'un lancement à l'autre, et sont faussées si Factorio
tourne en même temps : comparer plusieurs passes, jeu fermé.

`bench/run.sh check` (mod `stc-cachetest`) recâble le premier quai de
déchargement d'objets (trouvé par `remote.call("stc-bench", "test_bay")`) et
vérifie que le module le voit : à relancer après toute retouche du cache des fils.

Sans le mod Quality, la qualité `normal` est `hidden` : ne jamais filtrer
`prototypes.quality` sur ce champ.

## Température des fluides

Un fluide peut porter une température facultative (Py : gaz de cokerie à 100,
250 et 500 °C). Rien dans les trains 2.1 ne la voit (conditions, paramètre
fluide, filtres de pompe) : elle n'existe que **dans le nom de gare**, juste après
le fluide : `[fluid=X][virtual-signal=signal-thermometer-red]500[load]…`.
Sans température, le nom est octet pour octet celui d'avant.

- Module simple : `state.temperature`. MULTI partagé : `goods[i].temperature`,
  un même fluide une seule fois (les signaux ne distinguent pas les
  températures). Sonde typée : `storage.typed[un].temperature`, clé de dispatch
  `fluide@temp` (`TEMP.key`). Jamais avec une catégorie.
- Nom seulement : STC ne lit pas la température réelle des cuves.
- Export `get_models` : la température est rendue dans `group` (devant le
  marqueur de stockage) et répétée dans `temperature` : Train Foundry la met dans
  le nom de son interruption de déchargement, partagée par nom entre les trains.

Le journal du banc (`temps {…}`) donne le nom des gares vapeur de la boucle 1.

## Fantômes configurables

La config d'un fantôme vit dans ses **tags** (`stc2`, `stc2_typed`), que
`on_built` applique à la construction. Ouvrir un fantôme crée un état détaché
(`state.ghost`, rangé dans `storage.ghost_mains`). Pour une sonde typée, l'entrée
temporaire va dans `storage.typed`, et le fantôme est noté dans `storage.ghost_typed`.
Chaque modification réécrit les tags (`GHOST.save`, `refresh_and_update`), jamais
`refresh`. `GHOST.sweep` jette les états qu'aucune fenêtre ne montre plus. Le
moniteur est masqué sur un fantôme. Passer par `GHOST.main(un)` et
`GHOST.probe(un)`, et non par `storage.mains` ou `get_entity_by_unit_number`,
dans tout code de GUI.

## Plusieurs gares sur un module

Un fil porte une seule valeur à toutes les gares : avec plusieurs gares, chacune
appellerait le compte entier. Le module écrit donc lui-même la limite manuelle
de chaque gare (`stop.trains_limit`, `BUF.split_limits`) et décoche la limite par
circuit ; les trains déjà en route gardent leur place, le reste va un par gare.
Une gare qu'il ne pilote plus (débranchée, gare unique, limite décochée, module
retiré, conflit) retrouve sa limite et relit le fil (`BUF.release_split`). Le
journal du banc (`shared {…}`) montre les limites des deux paires de la boucle 1.

## Cache du parcours des fils

`discover()` ne reparcourt les fils que si un des réseaux notés au dernier
parcours a changé (`BUF.topology_fresh`). Il n'existe **aucun événement de fil**
en 2.1 : un réseau garde son `network_id` quand on le recâble, seul son
`connected_circuit_count` bouge. Un fil retiré puis un autre ajouté entre deux
vérifications passe donc inaperçu : d'où le reparcours forcé toutes les 600 ticks
et à l'ouverture de la GUI. Un module chargé ne lit le stock que par les signaux ;
seule la **capacité** (déchargement) et les gares dépendent du cache.

## Release

Le numéro de version vit dans **`info.json`**. **Un seul zip** depuis la 1.8.0
(canal 2.1 unique ; le double canal 2.0/2.1 est abandonné, donc plus de décalage de
MINOR). Cibles : `package`, `link`, `unlink`, `install`, `clean`.

Le reste — format du changelog, validation obligatoire par Geoffrey, entrées
publiées figées, règle du bump — est dans le socle `~/perso/factoto/CLAUDE.md`.
