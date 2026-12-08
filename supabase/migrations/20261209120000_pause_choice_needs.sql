-- The pause menu offers the five craving needs plus "just open it"; the
-- registered schema had an older list. Union of both so nothing already
-- recorded or already generated is rejected. (ledger._obj was dropped after
-- the registry was seeded, so the object is spelled out.)
update ledger.event_kind
   set payload_schema = jsonb_build_object(
     'type', 'object',
     'required', to_jsonb(array['app','need','proceeded']),
     'properties', '{"app":{"type":"string","maxLength":100},
       "need":{"enum":["calm","escape","stimulation","bored","reward","none","stressed","just_checking","close_it"]},
       "proceeded":{"type":"boolean"}}'::jsonb)
 where kind = 'app.pause_choice';
