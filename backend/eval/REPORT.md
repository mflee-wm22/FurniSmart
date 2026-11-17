# FurniSmart accuracy report

Match rule: IoU >= 0.5; objects smaller than 1.5% of the photo are ignored. Scored exactly as the app ships: confidence bar 0.25, the app's own bars {'tv': 0.4, 'window': 0.15, 'door': 0.3, 'bookshelf': 0.2}, then the scene rules (app/ai/scene_rules.py). Cabinet and wardrobe are scored together as "storage"; armchair counts as chair.

## Detection: COCO val2017 (7 classes labelled) - 57 photos

| class | real objects | found | wrong | missed | precision | recall | F1 |
|---|---|---|---|---|---|---|---|
| bed | 14 | 12 | 2 | 2 | 86% | 86% | 0.86 |
| chair | 62 | 46 | 9 | 16 | 84% | 74% | 0.79 |
| dining table | 15 | 8 | 2 | 7 | 80% | 53% | 0.64 |
| potted plant | 15 | 10 | 4 | 5 | 71% | 67% | 0.69 |
| refrigerator | 10 | 6 | 0 | 4 | 100% | 60% | 0.75 |
| sofa | 16 | 10 | 6 | 6 | 62% | 62% | 0.62 |
| tv | 23 | 19 | 6 | 4 | 76% | 83% | 0.79 |
| **all** | 155 | 111 | 29 | 44 | **79%** | **72%** | **0.75** |

## Detection: Open Images V7 validation + test (people checked which objects are in each photo) - 300 photos

| class | real objects | found | wrong | missed | precision | recall | F1 |
|---|---|---|---|---|---|---|---|
| bed | 123 | 104 | 10 | 19 | 91% | 85% | 0.88 |
| bookshelf | 25 | 4 | 7 | 21 | 36% | 16% | 0.22 |
| chair | 237 | 200 | 53 | 37 | 79% | 84% | 0.82 |
| coffee table | 50 | 36 | 5 | 14 | 88% | 72% | 0.79 |
| curtain | 65 | 31 | 17 | 34 | 65% | 48% | 0.55 |
| desk | 175 | 42 | 8 | 133 | 84% | 24% | 0.37 |
| dining table | 19 | 11 | 2 | 8 | 85% | 58% | 0.69 |
| door | 47 | 14 | 12 | 33 | 54% | 30% | 0.38 |
| lamp | 5 | 4 | 31 | 1 | 11% | 80% | 0.20 |
| mirror | 3 | 3 | 8 | 0 | 27% | 100% | 0.43 |
| potted plant | 42 | 24 | 10 | 18 | 71% | 57% | 0.63 |
| refrigerator | 19 | 17 | 3 | 2 | 85% | 89% | 0.87 |
| rug | 0 | 0 | 10 | 0 | 0% | 0% | 0.00 |
| side table | 92 | 36 | 25 | 56 | 59% | 39% | 0.47 |
| sofa | 108 | 53 | 0 | 55 | 100% | 49% | 0.66 |
| storage | 334 | 95 | 67 | 239 | 59% | 28% | 0.38 |
| tv | 19 | 18 | 16 | 1 | 53% | 95% | 0.68 |
| window | 125 | 54 | 29 | 71 | 65% | 43% | 0.52 |
| **all** | 1488 | 746 | 313 | 742 | **70%** | **50%** | **0.59** |

## Detection: both sets together - 357 photos

| class | real objects | found | wrong | missed | precision | recall | F1 |
|---|---|---|---|---|---|---|---|
| bed | 137 | 116 | 12 | 21 | 91% | 85% | 0.88 |
| bookshelf | 25 | 4 | 7 | 21 | 36% | 16% | 0.22 |
| chair | 299 | 246 | 62 | 53 | 80% | 82% | 0.81 |
| coffee table | 50 | 36 | 5 | 14 | 88% | 72% | 0.79 |
| curtain | 65 | 31 | 17 | 34 | 65% | 48% | 0.55 |
| desk | 175 | 42 | 8 | 133 | 84% | 24% | 0.37 |
| dining table | 34 | 19 | 4 | 15 | 83% | 56% | 0.67 |
| door | 47 | 14 | 12 | 33 | 54% | 30% | 0.38 |
| lamp | 5 | 4 | 31 | 1 | 11% | 80% | 0.20 |
| mirror | 3 | 3 | 8 | 0 | 27% | 100% | 0.43 |
| potted plant | 57 | 34 | 14 | 23 | 71% | 60% | 0.65 |
| refrigerator | 29 | 23 | 3 | 6 | 88% | 79% | 0.84 |
| rug | 0 | 0 | 10 | 0 | 0% | 0% | 0.00 |
| side table | 92 | 36 | 25 | 56 | 59% | 39% | 0.47 |
| sofa | 124 | 63 | 6 | 61 | 91% | 51% | 0.65 |
| storage | 334 | 95 | 67 | 239 | 59% | 28% | 0.38 |
| tv | 42 | 37 | 22 | 5 | 63% | 88% | 0.73 |
| window | 125 | 54 | 29 | 71 | 65% | 43% | 0.52 |
| **all** | 1643 | 857 | 342 | 786 | **71%** | **52%** | **0.60** |

## How reliable is a detection, by its confidence

Share of detections that were right, in each confidence band (both box sets). The app asks the user to confirm items below the band where this drops.

| confidence | right | wrong | right share |
|---|---|---|---|
| 0.25-0.35 | 79 | 92 | 46% |
| 0.35-0.45 | 91 | 58 | 61% |
| 0.45-0.60 | 163 | 92 | 64% |
| 0.60-1.00 | 505 | 85 | 86% |

## Which confidence bar is best for each class

Best F1 over bars 0.10 to 0.60 on both box sets (a tuning hint).

| class | F1 as shipped | best bar | best F1 |
|---|---|---|---|
| bed | 0.88 | 0.25 | 0.88 |
| bookshelf | 0.22 | 0.20 | 0.22 |
| chair | 0.81 | 0.25 | 0.81 |
| coffee table | 0.79 | 0.30 | 0.80 |
| curtain | 0.55 | 0.10 | 0.62 |
| desk | 0.37 | 0.15 | 0.39 |
| dining table | 0.67 | 0.10 | 0.69 |
| door | 0.38 | 0.15 | 0.44 |
| lamp | 0.20 | 0.40 | 0.24 |
| mirror | 0.43 | 0.20 | 0.43 |
| potted plant | 0.65 | 0.30 | 0.66 |
| refrigerator | 0.84 | 0.25 | 0.84 |
| rug | 0.00 | 0.10 | 0.00 |
| side table | 0.47 | 0.40 | 0.41 |
| sofa | 0.65 | 0.30 | 0.66 |
| storage | 0.38 | 0.15 | 0.41 |
| tv | 0.73 | 0.30 | 0.73 |
| window | 0.52 | 0.10 | 0.53 |

## Asking the user to check unsure items

An item is shown as "please check" when its confidence is under 0.45, or the detector's second choice for the same box scores at least 75% of its first choice.

| | count |
|---|---|
| wrong detections that get asked about | 251/496 = 51% |
| right detections that get asked about (one extra tap) | 274/895 = 31% |
| questions per photo | 1.5 |
| wrong type where the offered second choice is the right one | 13 |

## Detection: the owner's own photos - 6 photos

Labelled by hand without boxes: an object counts as found if the app reports it at least once.

| class | photos with it | found | wrong | missed | precision | recall | F1 |
|---|---|---|---|---|---|---|---|
| bed | 1 | 0 | 0 | 1 | 0% | 0% | 0.00 |
| bookshelf | 1 | 0 | 0 | 1 | 0% | 0% | 0.00 |
| chair | 2 | 2 | 0 | 0 | 100% | 100% | 1.00 |
| coffee table | 1 | 1 | 0 | 0 | 100% | 100% | 1.00 |
| curtain | 1 | 1 | 0 | 0 | 100% | 100% | 1.00 |
| desk | 2 | 2 | 0 | 0 | 100% | 100% | 1.00 |
| door | 2 | 1 | 0 | 1 | 100% | 50% | 0.67 |
| rug | 1 | 1 | 0 | 0 | 100% | 100% | 1.00 |
| sofa | 1 | 1 | 1 | 0 | 50% | 100% | 0.67 |
| storage | 2 | 1 | 0 | 1 | 100% | 50% | 0.67 |
| tv | 1 | 1 | 0 | 0 | 100% | 100% | 1.00 |
| tv stand | 1 | 0 | 0 | 1 | 0% | 0% | 0.00 |
| window | 4 | 3 | 0 | 1 | 100% | 75% | 0.86 |
| **all** | 20 | 14 | 1 | 6 | **93%** | **70%** | **0.80** |

| photo | truth | the app found |
|---|---|---|
| living.jpg | coffee table, curtain, sofa, tv, tv stand, window | coffee table, curtain, potted plant, sofa, tv |
| bedroom.jpg | bed, chair, desk, door, storage | chair, desk, door, sofa |
| study.jpg | bookshelf, chair, desk, rug, storage, window | chair, desk, rug, storage, window |
| empty1.jpg | door | (nothing) |
| empty2.jpg | window | window |
| empty3.jpg | window | window |

## Room type guess

Rows = the truth (COCO: the human captions), columns = the app's guess.

### coco

Correct: 42/57 = 74% (always answering the most common type would score 25%).

| truth \ guess | bedroom | dining_room | kitchen | living_room | study | other |
|---|---|---|---|---|---|---|
| bedroom | 12 | 0 | 0 | 1 | 0 | 1 |
| dining_room | 0 | 2 | 0 | 0 | 0 | 0 |
| kitchen | 0 | 2 | 5 | 1 | 0 | 6 |
| living_room | 0 | 0 | 0 | 14 | 0 | 0 |
| study | 0 | 1 | 0 | 1 | 9 | 2 |

### mine

Correct: 2/3 = 67% (always answering the most common type would score 33%).

| truth \ guess | bedroom | living_room | study | other |
|---|---|---|---|---|
| bedroom | 0 | 0 | 1 | 0 |
| living_room | 0 | 1 | 0 | 0 |
| study | 0 | 0 | 1 | 0 |

