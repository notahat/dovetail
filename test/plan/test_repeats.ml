(** Tests for [Repeats]. *)

open Dovetail_plan

let test_remove_keeps_the_first_of_each () =
  Alcotest.(check (list int))
    "first of each, in order" [ 3; 1; 2 ]
    (Repeats.remove [ 3; 1; 3; 2; 1; 3 ])

let test_remove_of_nothing_is_nothing () =
  Alcotest.(check (list int)) "empty" [] (Repeats.remove [])

let test_remove_by_compares_keys () =
  Alcotest.(check (list (pair string int)))
    "first of each name"
    [ ("a", 1); ("b", 2) ]
    (Repeats.remove_by ~key:fst [ ("a", 1); ("b", 2); ("a", 3) ])

let test_find_lists_each_occurrence_after_the_first () =
  Alcotest.(check (list int))
    "repeats in order" [ 3; 1; 3 ]
    (Repeats.find [ 3; 1; 3; 2; 1; 3 ])

let test_find_of_distinct_items_is_nothing () =
  Alcotest.(check (list int)) "no repeats" [] (Repeats.find [ 1; 2; 3 ])

let () =
  Alcotest.run "repeats"
    [
      ( "remove",
        [
          Alcotest.test_case "keeps the first of each" `Quick
            test_remove_keeps_the_first_of_each;
          Alcotest.test_case "of nothing is nothing" `Quick
            test_remove_of_nothing_is_nothing;
          Alcotest.test_case "remove_by compares keys" `Quick
            test_remove_by_compares_keys;
        ] );
      ( "find",
        [
          Alcotest.test_case "lists each occurrence after the first" `Quick
            test_find_lists_each_occurrence_after_the_first;
          Alcotest.test_case "of distinct items is nothing" `Quick
            test_find_of_distinct_items_is_nothing;
        ] );
    ]
