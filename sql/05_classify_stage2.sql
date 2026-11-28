-- 2段目: 1段目で食べ物と判定した写真だけを21分類にかける
--   scripts/gen_classify_sql.py で taxonomy/categories.json から生成したもの
USE WAREHOUSE FOOD_MAP_WH;
INSERT INTO FOOD_PHOTO_MAP.CORE.PHOTO_LABELS (photo_id, labels, raw_result, error, run_name)
WITH r AS (
  SELECT m.photo_id,
         AI_CLASSIFY(
           TO_FILE('@FOOD_PHOTO_MAP.CORE.PHOTOS', 'classify/' || m.photo_id || '.jpg'),
           ARRAY_CONSTRUCT(
    OBJECT_CONSTRUCT('label', 'ramen', 'description', 'Any ramen: Jiro-style piled with bean sprouts, tsukemen with separate dipping soup, mazesoba or abura soba without soup, tantanmen, champon, hiyashi chuka.'),
    OBJECT_CONSTRUCT('label', 'japanese noodles', 'description', 'Udon, soba, somen, Okinawa soba, yakisoba, yaki udon. Ramen-style noodles, including Jiro-style and tsukemen, belong to ramen instead.'),
    OBJECT_CONSTRUCT('label', 'sushi and sashimi', 'description', 'Sushi of any style, sashimi, raw seafood, and rice bowls topped with raw fish such as kaisendon or tekkadon.'),
    OBJECT_CONSTRUCT('label', 'rice bowl', 'description', 'Only when a rice bowl with cooked topping is the main dish: gyudon, katsudon, oyakodon, tendon, unadon. Not a small side bowl of rice.'),
    OBJECT_CONSTRUCT('label', 'japanese home-style meal', 'description', 'Japanese set meals and home dishes: grilled fish, simmered dishes, miso soup, onigiri, rice porridge, tamagoyaki, pickles, bento, kaiseki courses.'),
    OBJECT_CONSTRUCT('label', 'fried food', 'description', 'Deep-fried items as the main dish, including set meals: tonkatsu, karaage, tempura, korokke, kushikatsu, fried chicken, fish and chips, fries.'),
    OBJECT_CONSTRUCT('label', 'yakitori and skewers', 'description', 'Grilled skewers: yakitori, kushiyaki, tsukune, grilled meat or vegetables on sticks. Deep-fried skewers are fried food.'),
    OBJECT_CONSTRUCT('label', 'grilled meat and steak', 'description', 'Yakiniku, horumon, jingisukan, steak, ribs, roast or barbecued meat, grilled meat on a plate or grill. Breaded or deep-fried meat is fried food.'),
    OBJECT_CONSTRUCT('label', 'hot pot', 'description', 'Dishes cooked or served in a shared pot: shabu-shabu, sukiyaki, motsunabe, chanko, oden, Korean jjigae, Chinese hot pot.'),
    OBJECT_CONSTRUCT('label', 'okonomiyaki and teppanyaki', 'description', 'Okonomiyaki, monjayaki, takoyaki, and food cooked on a teppan griddle in front of the diner.'),
    OBJECT_CONSTRUCT('label', 'curry', 'description', 'Japanese curry rice, Indian, Nepalese or Thai curry, curry udon, keema; any dish where curry sauce is the main element.'),
    OBJECT_CONSTRUCT('label', 'chinese food', 'description', 'Chinese and Japanese-Chinese dishes: gyoza, dumplings, mapo tofu, fried rice, ebi chili, peking duck, spring rolls, buns, dim sum.'),
    OBJECT_CONSTRUCT('label', 'korean food', 'description', 'Korean dishes: bibimbap, samgyeopsal, Korean fried chicken, tteokbokki, kimchi, naengmyeon, gimbap, banchan side dishes.'),
    OBJECT_CONSTRUCT('label', 'other asian and world food', 'description', 'Thai, Vietnamese, Indonesian, Middle Eastern, Mexican, Spanish or other world dishes: pho, pad thai, tacos, falafel, hummus, paella.'),
    OBJECT_CONSTRUCT('label', 'italian food', 'description', 'Pasta, pizza, risotto, lasagna, gnocchi, carpaccio, bruschetta and other Italian dishes, including Japanese-style pasta.'),
    OBJECT_CONSTRUCT('label', 'western dishes', 'description', 'Yoshoku and French or European plates: hamburg steak, omurice, gratin, hayashi rice, stews, soups, salads, egg dishes like deviled eggs, seafood platters.'),
    OBJECT_CONSTRUCT('label', 'bread, burgers and sandwiches', 'description', 'Hamburgers, hot dogs, sandwiches, toast, bakery bread and pastries such as croissants, curry bread, melon pan.'),
    OBJECT_CONSTRUCT('label', 'sweets and desserts', 'description', 'Cakes, ice cream, parfaits, pancakes, waffles, crepes, Japanese wagashi, fruit desserts, snacks and confectionery.'),
    OBJECT_CONSTRUCT('label', 'drinks', 'description', 'A photo whose main subject is a drink: coffee, tea, juice, smoothie, beer, sake, wine, cocktails.'),
    OBJECT_CONSTRUCT('label', 'other food', 'description', 'Food or meals that clearly do not fit any other food category.'),
    OBJECT_CONSTRUCT('label', 'not food', 'description', 'No real food is the subject: people, scenery, storefronts, menus, screenshots, packaged products, or food shown on a screen or printed image.')
           ),
           OBJECT_CONSTRUCT('task_description', 'Classify a phone photo taken at a meal by the food or drink that is visible. Return every category clearly shown as a main dish; ignore small side items like a bowl of plain rice.', 'output_mode', 'multi'),
           TRUE
         ) AS res
  FROM FOOD_PHOTO_MAP.CORE.PHOTOS_META m
  WHERE m.photo_id IN (SELECT photo_id FROM FOOD_PHOTO_MAP.CORE.PHOTO_LABELS WHERE run_name = 'stage1' AND labels[0]::STRING = 'food')
)
SELECT photo_id, res:value:labels::ARRAY, res::VARIANT, res:error::STRING, 'stage2' FROM r;
