# FurniSmart accuracy report

Test set: 57 real photos from COCO val2017 (boxes and captions drawn by people).
Match rule: IoU >= 0.5; objects smaller than 1.5% of the photo are ignored.
COCO has no label for lamp, wardrobe, desk etc., so only the classes below can be scored.

## Detection as the app ships it (confidence 0.25, stricter for ['tv'])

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

## Which confidence bar is best for each class

Best F1 over bars 0.10 to 0.60 (a hint for tuning, measured on this set only).

| class | F1 as shipped | best bar | best F1 |
|---|---|---|---|
| bed | 0.86 | 0.10 | 0.86 |
| chair | 0.79 | 0.30 | 0.80 |
| dining table | 0.64 | 0.10 | 0.64 |
| potted plant | 0.69 | 0.30 | 0.71 |
| refrigerator | 0.75 | 0.25 | 0.75 |
| sofa | 0.62 | 0.60 | 0.69 |
| tv | 0.79 | 0.40 | 0.79 |

## Room type guess

Correct: 41/57 = 72% (always answering the most common type would score 25%).

Rows = what the caption says, columns = what the app guessed.

| caption \ guess | bedroom | dining_room | kitchen | living_room | study | other |
|---|---|---|---|---|---|---|
| bedroom | 11 | 0 | 0 | 2 | 1 | 0 |
| dining_room | 0 | 2 | 0 | 0 | 0 | 0 |
| kitchen | 0 | 2 | 5 | 2 | 0 | 5 |
| living_room | 0 | 0 | 0 | 14 | 0 | 0 |
| study | 0 | 1 | 0 | 1 | 9 | 2 |
