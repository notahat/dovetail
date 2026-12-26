(** Tests for [Translate]'s [Index_scan] rewrite, for a table's key.

    A restrict over a full scan, renamed or not, becomes an [Index_scan] through
    the key's index when its conjuncts limit the first attributes of the table's
    key: equalities with literals, and then a lower and an upper limit on the
    next. Any other conjuncts stay in a [Filter] above. A restrict that gives
    the whole key a value is a [Key_lookup] instead, as
    [test_translate_key_lookup] covers. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

(* A [loans] table keyed by [book_id] and then [member_id]. *)
let find_table_kind table_name : Relation.kind option =
  let qualifier = Some "loans" in
  match table_name with
  | "loans" ->
      Some
        {
          row_kind =
            [
              { name = "book_id"; kind = Int64; qualifier };
              { name = "member_id"; kind = Int64; qualifier };
            ];
          refinements =
            [
              Key
                [
                  { qualifier; name = "book_id" };
                  { qualifier; name = "member_id" };
                ];
            ];
        }
  | _ -> None

let loans : Logical.t = Scan { table_name = "loans"; written_as = "scan" }

let compare_attribute ?qualifier name operator value : _ Expression.t =
  Compare
    {
      left = Attribute_reference { qualifier; name };
      operator;
      right = Literal (Int64 value);
    }

(* Check that restricting [input] by [conjuncts] gives [expected]. *)
let check_restrict ?(input = loans) description conjuncts expected =
  let predicate = Option.get (Expression.build_conjunction conjuncts) in
  Alcotest.check physical_testable description expected
    (Translate.translate
       ~find_table:(find_table_with_kind find_table_kind)
       (Restrict { input; predicate; written_as = "restrict" }))

let scan range : Physical.t =
  Index_scan
    {
      table_name = "loans";
      index =
        { attribute_names = [ "book_id"; "member_id" ]; is_for_key = true };
      range;
    }

let limit_book ?lower ?upper () : Attribute_range.t =
  {
    equalities = [];
    limits = Some { attribute_name = "book_id"; lower; upper };
  }

let equal_book value : Attribute_range.t =
  { equalities = [ ("book_id", Int64 value) ]; limits = None }

let included value : Attribute_range.limit =
  { value = Int64 value; is_included = true }

let excluded value : Attribute_range.limit =
  { value = Int64 value; is_included = false }

let test_each_operator_with_the_attribute_first () =
  let check_operator description operator range =
    check_restrict description
      [ compare_attribute "book_id" operator 5L ]
      (scan range)
  in
  check_operator "book_id = 5" Equal (equal_book 5L);
  check_operator "book_id < 5" Less (limit_book ~upper:(excluded 5L) ());
  check_operator "book_id <= 5" Less_equal (limit_book ~upper:(included 5L) ());
  check_operator "book_id > 5" Greater (limit_book ~lower:(excluded 5L) ());
  check_operator "book_id >= 5" Greater_equal
    (limit_book ~lower:(included 5L) ())

let test_each_operator_with_the_literal_first () =
  let check_operator description operator range =
    check_restrict description
      [
        Compare
          {
            left = Literal (Int64 5L);
            operator;
            right = Attribute_reference { qualifier = None; name = "book_id" };
          };
      ]
      (scan range)
  in
  check_operator "5 = book_id" Equal (equal_book 5L);
  check_operator "5 < book_id" Less (limit_book ~lower:(excluded 5L) ());
  check_operator "5 <= book_id" Less_equal (limit_book ~lower:(included 5L) ());
  check_operator "5 > book_id" Greater (limit_book ~upper:(excluded 5L) ());
  check_operator "5 >= book_id" Greater_equal
    (limit_book ~upper:(included 5L) ())

let test_not_equal_is_not_a_limit () =
  check_restrict "stays a filter"
    [ compare_attribute "book_id" Not_equal 5L ]
    (Filter
       {
         input = Full_scan { table_name = "loans" };
         predicate = compare_attribute "book_id" Not_equal 5L;
       })

let test_other_conjuncts_stay_in_a_filter () =
  check_restrict "a second lower limit, and a later attribute"
    [
      compare_attribute "book_id" Greater 5L;
      compare_attribute "book_id" Greater 7L;
      compare_attribute "member_id" Equal 2L;
    ]
    (Filter
       {
         input = scan (limit_book ~lower:(excluded 5L) ());
         predicate =
           And
             ( compare_attribute "book_id" Greater 7L,
               compare_attribute "member_id" Equal 2L );
       })

let test_a_renamed_table_is_read_by_range () =
  check_restrict
    ~input:(Requalify { input = loans; qualifier = "l" })
    "renamed"
    [ compare_attribute ~qualifier:"l" "book_id" Equal 5L ]
    (Requalify { input = scan (equal_book 5L); qualifier = "l" })

let () =
  Alcotest.run "translate_key_range"
    [
      ( "key range",
        [
          Alcotest.test_case "each operator, with the attribute first" `Quick
            test_each_operator_with_the_attribute_first;
          Alcotest.test_case "each operator, with the literal first" `Quick
            test_each_operator_with_the_literal_first;
          Alcotest.test_case "not equal isn't a limit" `Quick
            test_not_equal_is_not_a_limit;
          Alcotest.test_case "other conjuncts stay in a filter" `Quick
            test_other_conjuncts_stay_in_a_filter;
          Alcotest.test_case "a renamed table is read by range" `Quick
            test_a_renamed_table_is_read_by_range;
        ] );
    ]
