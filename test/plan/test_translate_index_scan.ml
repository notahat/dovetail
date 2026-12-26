(** Tests for [Translate]'s [Index_scan] rewrite, for indexes made with [index].

    A restrict over a full scan, renamed or not, becomes an [Index_scan] when it
    has an equality between an indexed attribute and a literal, unless another
    of the table's indexes takes fewer reads. Any other conjuncts stay in a
    [Filter] above. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

(* [loans] is keyed by [book_id] and then [member_id], and has indexes made on
   [member_id], [branch] and [note], in that order. [members] has no index.
   [find_index_with_fewest_reads] is what choosing between a table's indexes asks. *)
let find_table ?(find_index_with_fewest_reads = pick_first_candidate) table_name
    : Table_summary.t option =
  let make_table names_and_kinds ~key ~indexed_attributes : Table_summary.t =
    let qualifier = Some table_name in
    {
      declaration =
        {
          kind =
            {
              row_kind =
                List.map
                  (fun (name, kind) : Row.attribute ->
                    { name; kind; qualifier })
                  names_and_kinds;
              refinements =
                [
                  Key
                    (List.map
                       (fun name : Row.attribute_reference ->
                         { qualifier; name })
                       key);
                ];
            };
          generated_attribute = None;
          indexed_attributes;
        };
      row_count = lazy 100;
      find_index_with_fewest_reads;
    }
  in
  match table_name with
  | "loans" ->
      Some
        (make_table
           [
             ("book_id", Scalar.Int64);
             ("member_id", Int64);
             ("branch", Int64);
             ("days", Int64);
             ("note", Optional String);
           ]
           ~key:[ "book_id"; "member_id" ]
           ~indexed_attributes:[ "member_id"; "branch"; "note" ])
  | "members" ->
      Some
        (make_table
           [ ("id", Scalar.Int64); ("age", Int64) ]
           ~key:[ "id" ] ~indexed_attributes:[])
  | _ -> None

let scan table_name : Logical.t = Scan { table_name; written_as = "scan" }

let translate ?find_index_with_fewest_reads plan =
  Translate.translate
    ~find_table:(find_table ?find_index_with_fewest_reads)
    plan

let compare_attribute ?qualifier name operator value : _ Expression.t =
  Compare
    {
      left = Attribute_reference { qualifier; name };
      operator;
      right = Literal value;
    }

let equals ?qualifier name value =
  compare_attribute ?qualifier name Equal (Scalar.Int64 value)

let restrict input conjuncts : Logical.t =
  Restrict
    {
      input;
      predicate = Option.get (Expression.build_conjunction conjuncts);
      written_as = "restrict";
    }

let check_restrict ?(input = scan "loans") ?find_index_with_fewest_reads
    description conjuncts expected =
  Alcotest.check physical_testable description expected
    (translate ?find_index_with_fewest_reads (restrict input conjuncts))

let index_scan attribute_name value : Physical.t =
  Index_scan
    {
      table_name = "loans";
      index = { attribute_names = [ attribute_name ]; is_for_key = false };
      range = { equalities = [ (attribute_name, value) ]; limits = None };
    }

let key_index_scan range : Physical.t =
  Index_scan
    {
      table_name = "loans";
      index =
        { attribute_names = [ "book_id"; "member_id" ]; is_for_key = true };
      range;
    }

let filter input predicate : Physical.t = Filter { input; predicate }

let test_an_equality_uses_the_index () =
  check_restrict "bare" [ equals "branch" 3L ] (index_scan "branch" (Int64 3L));
  check_restrict "qualified"
    [ equals ~qualifier:"loans" "branch" 3L ]
    (index_scan "branch" (Int64 3L));
  check_restrict "literal first"
    [
      Compare
        {
          left = Literal (Int64 3L);
          operator = Equal;
          right = Attribute_reference { qualifier = None; name = "branch" };
        };
    ]
    (index_scan "branch" (Int64 3L));
  check_restrict "missing value"
    [ compare_attribute "note" Equal None ]
    (index_scan "note" None)

let test_a_renamed_table_uses_the_index () =
  check_restrict
    ~input:(Requalify { input = scan "loans"; qualifier = "l" })
    "renamed"
    [ equals ~qualifier:"l" "branch" 3L ]
    (Requalify { input = index_scan "branch" (Int64 3L); qualifier = "l" })

let test_other_conditions_stay_in_a_filter () =
  let days = compare_attribute "days" Less (Int64 9L) in
  check_restrict "other attribute"
    [ days; equals "branch" 3L ]
    (filter (index_scan "branch" (Int64 3L)) days)

(* The range of [loans]' key where [book_id] is more than 1. *)
let after_book_1 : Attribute_range.t =
  {
    equalities = [];
    limits =
      Some
        {
          attribute_name = "book_id";
          lower = Some { value = Int64 1L; is_included = false };
          upper = None;
        };
  }

let is_after_book_1 = compare_attribute "book_id" Greater (Int64 1L)

let test_uses_the_index_that_takes_the_fewest_reads () =
  let conjuncts =
    [ is_after_book_1; equals "member_id" 4L; equals "branch" 3L ]
  in
  let check_picking place expected_scan first_left second_left =
    check_restrict
      ~find_index_with_fewest_reads:(fun ~limit:_ candidates ->
        List.nth_opt candidates place)
      (Printf.sprintf "candidate %d" place)
      conjuncts
      (filter expected_scan
         (Option.get (Expression.build_conjunction [ first_left; second_left ])))
  in
  check_picking 0
    (key_index_scan after_book_1)
    (equals "member_id" 4L) (equals "branch" 3L);
  check_picking 1
    (index_scan "member_id" (Int64 4L))
    is_after_book_1 (equals "branch" 3L);
  check_picking 2
    (index_scan "branch" (Int64 3L))
    is_after_book_1 (equals "member_id" 4L)

(* Finds that the first candidate takes [reads] reads, and any others more. *)
let first_takes reads ~limit candidates =
  if reads <= limit then List.nth_opt candidates 0 else None

(* [loans] has 100 rows. *)
let test_reads_in_full_unless_an_index_takes_fewer_reads () =
  check_restrict ~find_index_with_fewest_reads:(first_takes 99) "fewer"
    [ equals "branch" 3L ]
    (index_scan "branch" (Int64 3L));
  check_restrict ~find_index_with_fewest_reads:(first_takes 100) "as many"
    [ equals "branch" 3L ]
    (filter (Full_scan { table_name = "loans" }) (equals "branch" 3L))

let test_uses_the_key's_index_rather_than_reading_in_full () =
  check_restrict ~find_index_with_fewest_reads:(first_takes 100)
    "nothing takes fewer"
    [ equals "branch" 3L; is_after_book_1 ]
    (filter (key_index_scan after_book_1) (equals "branch" 3L))

let test_a_subquery_never_reads_in_full_instead_of_an_index () =
  let check description conjuncts expected_plan =
    let subquery = restrict (scan "loans") conjuncts in
    Alcotest.check physical_testable description
      (filter
         (Full_scan { table_name = "members" })
         (Exists { plan = expected_plan; runs = Once }))
      (translate ~find_index_with_fewest_reads:(first_takes 200)
         (restrict (scan "members") [ Exists subquery ]))
  in
  check "one index" [ equals "branch" 3L ] (index_scan "branch" (Int64 3L));
  check "the first of two indexes"
    [ equals "branch" 3L; equals "member_id" 4L ]
    (filter (index_scan "member_id" (Int64 4L)) (equals "branch" 3L))

(* Finding which takes the fewest reads takes time, so it mustn't happen when
   there's nothing to choose between. *)
let test_does_not_search_when_there_is_no_choice () =
  let find_index_with_fewest_reads ~limit:_ _candidates =
    Alcotest.fail "searched the indexes"
  in
  check_restrict ~find_index_with_fewest_reads "the key's index"
    [ is_after_book_1 ]
    (key_index_scan after_book_1);
  check_restrict ~find_index_with_fewest_reads "whole key"
    [ equals "branch" 3L; equals "book_id" 1L; equals "member_id" 2L ]
    (filter
       (Key_lookup
          {
            table_name = "loans";
            key = [ ("book_id", Int64 1L); ("member_id", Int64 2L) ];
          })
       (equals "branch" 3L))

(* The first candidate wins a tie, so their order matters. [loans]' index on
   [member_id] was made before its index on [branch]. *)
let test_compares_the_key's_index_first_and_then_the_oldest () =
  check_restrict "key's index written last"
    [ equals "branch" 3L; equals "book_id" 1L ]
    (filter
       (key_index_scan
          { equalities = [ ("book_id", Int64 1L) ]; limits = None })
       (equals "branch" 3L));
  check_restrict "oldest index written last"
    [ equals "branch" 3L; equals "member_id" 4L ]
    (filter (index_scan "member_id" (Int64 4L)) (equals "branch" 3L))

let test_uses_the_first_equality_for_one_index () =
  check_restrict "two values"
    [ equals "branch" 3L; equals "branch" 4L ]
    (filter (index_scan "branch" (Int64 3L)) (equals "branch" 4L))

let test_other_restricts_do_not_use_the_index () =
  let filtered_scan = filter (Full_scan { table_name = "loans" }) in
  check_restrict "a limit"
    [ compare_attribute "branch" Less (Int64 3L) ]
    (filtered_scan (compare_attribute "branch" Less (Int64 3L)));
  check_restrict "an attribute with no index"
    [ equals "days" 3L ]
    (filtered_scan (equals "days" 3L));
  check_restrict "either of two values"
    [ Or (equals "branch" 3L, equals "branch" 4L) ]
    (filtered_scan (Or (equals "branch" 3L, equals "branch" 4L)))

(* [loans] joined with [members] on [members]' key, with [loans] restricted to
   a branch. *)
let test_a_side_of_a_join_uses_the_index () =
  let member_id : Row.attribute_reference =
    { qualifier = Some "loans"; name = "member_id" }
  in
  let plan : Logical.t =
    Restrict
      {
        input =
          Cross_product
            {
              left = restrict (scan "loans") [ equals "branch" 3L ];
              right = scan "members";
              written_as = "join";
            };
        predicate =
          Compare
            {
              left = Attribute_reference member_id;
              operator = Equal;
              right =
                Attribute_reference { qualifier = Some "members"; name = "id" };
            };
        written_as = "join";
      }
  in
  Alcotest.check physical_testable "outer read through the index"
    (Lookup_join
       {
         outer = index_scan "branch" (Int64 3L);
         inner_table_name = "members";
         inner_qualifier = None;
         inner_predicate = None;
         lookup =
           { index = key_index [ "id" ]; equalities = [ ("id", member_id) ] };
         inner_position = `Right;
       })
    (translate plan)

let () =
  Alcotest.run "translate_index_scan"
    [
      ( "index scan",
        [
          Alcotest.test_case "an equality uses the index" `Quick
            test_an_equality_uses_the_index;
          Alcotest.test_case "a renamed table uses the index" `Quick
            test_a_renamed_table_uses_the_index;
          Alcotest.test_case "other conditions stay in a filter" `Quick
            test_other_conditions_stay_in_a_filter;
          Alcotest.test_case "uses the index that takes the fewest reads" `Quick
            test_uses_the_index_that_takes_the_fewest_reads;
          Alcotest.test_case "reads in full unless an index takes fewer reads"
            `Quick test_reads_in_full_unless_an_index_takes_fewer_reads;
          Alcotest.test_case "uses the key's index rather than reading in full"
            `Quick test_uses_the_key's_index_rather_than_reading_in_full;
          Alcotest.test_case
            "a subquery never reads in full instead of an index" `Quick
            test_a_subquery_never_reads_in_full_instead_of_an_index;
          Alcotest.test_case "doesn't search when there is no choice" `Quick
            test_does_not_search_when_there_is_no_choice;
          Alcotest.test_case
            "compares the key's index first and then the oldest" `Quick
            test_compares_the_key's_index_first_and_then_the_oldest;
          Alcotest.test_case "uses the first equality for one index" `Quick
            test_uses_the_first_equality_for_one_index;
          Alcotest.test_case "other restricts don't use the index" `Quick
            test_other_restricts_do_not_use_the_index;
          Alcotest.test_case "a side of a join uses the index" `Quick
            test_a_side_of_a_join_uses_the_index;
        ] );
    ]
