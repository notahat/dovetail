(** End-to-end tests for [Eval] on [Physical.Lookup_join]. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(* The matched (user, order) pairs that the canonical lookup join --
   stream [orders], probe [users] by [orders.user_id] -- should produce.
   Streaming [orders] means visiting orders in key order; each
   probe is at most one row. Six orders, all with a matching user_id. *)
let expected_user_then_order_rows : Row.value list =
  let user index = List.nth expected_users_rows index in
  let order index = List.nth expected_orders_rows index in
  let pair user_index order_index =
    Array.append (user user_index) (order order_index)
  in
  [
    pair 0 0;
    (* Alice + Coffee *)
    pair 0 1;
    (* Alice + Bagel *)
    pair 1 2;
    (* Bob + Tea *)
    pair 2 3;
    (* Carol + Sandwich *)
    pair 2 4;
    (* Carol + Cake *)
    pair 4 5;
    (* Eve + Cookie *)
  ]

(* The same matched pairs as above, but with [orders] attributes first and
   [users] attributes second. Used for the [inner_position = Right] case. *)
let expected_order_then_user_rows : Row.value list =
  let user index = List.nth expected_users_rows index in
  let order index = List.nth expected_orders_rows index in
  let pair order_index user_index =
    Array.append (order order_index) (user user_index)
  in
  [ pair 0 0; pair 1 0; pair 2 1; pair 3 2; pair 4 2; pair 5 4 ]

let orders_user_id_attribute =
  qualified_row_attribute_reference ~qualifier:"orders" ~name:"user_id"

let orders_id_attribute =
  qualified_row_attribute_reference ~qualifier:"orders" ~name:"id"

let canonical_lookup_join_plan inner_position : Plan.Physical.t =
  lookup_join ~inner_table_name:"users"
    ~key:[ ("id", orders_user_id_attribute) ]
    ~inner_position
    (Full_scan { table_name = "orders" })

let test_lookup_join_left_yields_matched_pairs () =
  let _kind, rows =
    evaluate_against_fixture (canonical_lookup_join_plan `Left)
  in
  Alcotest.(check row_list_testable)
    "six matched (user, order) pairs in outer (orders) order"
    expected_user_then_order_rows rows

let test_lookup_join_left_kind_has_inner_then_outer_attributes () =
  let kind, _rows =
    evaluate_against_fixture (canonical_lookup_join_plan `Left)
  in
  let qualified_attribute_names =
    List.map Row.attribute_name_to_string kind.row_kind
  in
  Alcotest.(check (list string))
    "attributes are users.* (inner) followed by orders.* (outer)"
    [
      "users.id";
      "users.name";
      "users.email";
      "users.active";
      "orders.id";
      "orders.user_id";
      "orders.description";
      "orders.amount";
    ]
    qualified_attribute_names;
  Alcotest.(check int)
    "no refinements for derived relations" 0
    (List.length kind.refinements)

let test_lookup_join_right_yields_matched_pairs () =
  let _kind, rows =
    evaluate_against_fixture (canonical_lookup_join_plan `Right)
  in
  Alcotest.(check row_list_testable)
    "six matched (order, user) pairs in outer (orders) order"
    expected_order_then_user_rows rows

let test_lookup_join_right_kind_has_outer_then_inner_attributes () =
  let kind, _rows =
    evaluate_against_fixture (canonical_lookup_join_plan `Right)
  in
  let qualified_attribute_names =
    List.map Row.attribute_name_to_string kind.row_kind
  in
  Alcotest.(check (list string))
    "attributes are orders.* (outer) followed by users.* (inner)"
    [
      "orders.id";
      "orders.user_id";
      "orders.description";
      "orders.amount";
      "users.id";
      "users.name";
      "users.email";
      "users.active";
    ]
    qualified_attribute_names

(* When the probe key has no match in the inner, the outer row is
   dropped silently. The fixture's natural join doesn't exercise this --
   every order's user_id resolves to a real user -- so we synthesise a
   plan that probes [users] by [orders.id]. Orders has ids 1..6, users
   has ids 1..5, so order 6 (Cookie) misses and the result has five
   rows instead of six. *)
let test_lookup_join_drops_outer_rows_whose_probe_misses () =
  let plan : Plan.Physical.t =
    lookup_join ~inner_table_name:"users"
      ~key:[ ("id", orders_id_attribute) ]
      ~inner_position:`Left
      (Full_scan { table_name = "orders" })
  in
  let _kind, rows = evaluate_against_fixture plan in
  Alcotest.(check int) "five rows -- order 6 misses" 5 (List.length rows)

(* The canonical join, keeping only the probed users that satisfy
   [inner_predicate]. *)
let filtered_lookup_join_plan ~inner_position inner_predicate : Plan.Physical.t
    =
  lookup_join ~inner_predicate ~inner_table_name:"users"
    ~key:[ ("id", orders_user_id_attribute) ]
    ~inner_position
    (Full_scan { table_name = "orders" })

let test_lookup_join_drops_rows_the_inner_predicate_rejects () =
  let _kind, rows =
    evaluate_against_fixture
      (filtered_lookup_join_plan ~inner_position:`Left
         (expression_attribute_reference "active"))
  in
  let expected =
    List.filteri
      (fun index _row -> List.mem index [ 0; 1; 3; 4 ])
      expected_user_then_order_rows
  in
  Alcotest.(check row_list_testable)
    "only Alice's and Carol's orders" expected rows

(* Both sides have an [id]. If it meant the order's, Bob's order 3 would be
   kept too. *)
let test_lookup_join_inner_predicate_bare_name_is_the_inner's () =
  let _kind, rows =
    evaluate_against_fixture
      (filtered_lookup_join_plan ~inner_position:`Right
         (expression_compare
            ~left:(expression_attribute_reference "id")
            ~operator:Greater
            ~right:(expression_literal (Scalar.Int64 2L))))
  in
  let expected =
    List.filteri
      (fun index _row -> List.mem index [ 3; 4; 5 ])
      expected_order_then_user_rows
  in
  Alcotest.(check row_list_testable)
    "only Carol's and Eve's orders" expected rows

(* [exists(orders | filter orders.user_id = users.id and
   orders.description = "Cake")]: whether the probed user ordered cake. *)
let user_ordered_cake : Plan.Physical.expression =
  Exists
    (physical_subquery
       (Filter
          {
            input = Full_scan { table_name = "orders" };
            predicate =
              expression_and
                ~left:
                  (expression_compare
                     ~left:(Attribute_reference orders_user_id_attribute)
                     ~operator:Equal
                     ~right:
                       (expression_qualified_attribute_reference
                          ~qualifier:"users" ~name:"id"))
                ~right:
                  (expression_compare
                     ~left:
                       (expression_qualified_attribute_reference
                          ~qualifier:"orders" ~name:"description")
                     ~operator:Equal
                     ~right:(expression_literal (Scalar.String "Cake")));
          }))

let test_lookup_join_runs_a_subquery_in_the_inner_predicate () =
  let _kind, rows =
    evaluate_against_fixture
      (filtered_lookup_join_plan ~inner_position:`Left user_ordered_cake)
  in
  let expected =
    List.filteri
      (fun index _row -> List.mem index [ 3; 4 ])
      expected_user_then_order_rows
  in
  Alcotest.(check row_list_testable) "only Carol's orders" expected rows

(* The join runs inside [exists], once for each order. The join's other side
   is [orders] too, but the inner predicate only sees the probed user and the
   enclosing order, so its [orders.id] is the enclosing order's. An order is
   kept when its id is the id of a user with orders, which rules out order 4
   (Dave has none) and order 6 (there's no user 6). *)
let test_lookup_join_inner_predicate_sees_enclosing_rows () =
  let join =
    filtered_lookup_join_plan ~inner_position:`Left
      (expression_compare
         ~left:
           (expression_qualified_attribute_reference ~qualifier:"users"
              ~name:"id")
         ~operator:Equal ~right:(Attribute_reference orders_id_attribute))
  in
  let _kind, rows =
    evaluate_against_fixture
      (Filter
         {
           input = Full_scan { table_name = "orders" };
           predicate = Exists (physical_subquery join);
         })
  in
  let order index = List.nth expected_orders_rows index in
  Alcotest.(check row_list_testable)
    "orders 1, 2, 3 and 5"
    [ order 0; order 1; order 2; order 4 ]
    rows

(* The canonical join, with the probed users renamed to [u]. *)
let renamed_lookup_join_plan ?inner_predicate () : Plan.Physical.t =
  lookup_join ~inner_qualifier:"u" ?inner_predicate ~inner_table_name:"users"
    ~key:[ ("id", orders_user_id_attribute) ]
    ~inner_position:`Left
    (Full_scan { table_name = "orders" })

let u_id = expression_qualified_attribute_reference ~qualifier:"u" ~name:"id"

let test_lookup_join_inner_qualifier_renames_only_the_inner () =
  let kind, rows = evaluate_against_fixture (renamed_lookup_join_plan ()) in
  Alcotest.(check (list string))
    "attributes are u.* followed by orders.*"
    [
      "u.id";
      "u.name";
      "u.email";
      "u.active";
      "orders.id";
      "orders.user_id";
      "orders.description";
      "orders.amount";
    ]
    (List.map Row.attribute_name_to_string kind.row_kind);
  Alcotest.(check row_list_testable)
    "the rows are unchanged" expected_user_then_order_rows rows

let test_lookup_join_inner_predicate_uses_the_inner_qualifier () =
  let inner_predicate =
    expression_compare ~left:u_id ~operator:Greater
      ~right:(expression_literal (Scalar.Int64 2L))
  in
  let _kind, rows =
    evaluate_against_fixture (renamed_lookup_join_plan ~inner_predicate ())
  in
  let expected =
    List.filteri
      (fun index _row -> List.mem index [ 3; 4; 5 ])
      expected_user_then_order_rows
  in
  Alcotest.(check row_list_testable)
    "only Carol's and Eve's orders" expected rows

(* The join runs inside [exists], once for each user. Its inner is [users]
   too, but renamed to [u], so [users.id] is the enclosing user's id. A user
   is kept when they have orders. *)
let test_lookup_join_inner_qualifier_hides_the_table_name () =
  let inner_predicate =
    expression_compare ~left:u_id ~operator:Equal
      ~right:
        (expression_qualified_attribute_reference ~qualifier:"users" ~name:"id")
  in
  let join = renamed_lookup_join_plan ~inner_predicate () in
  let _kind, rows =
    evaluate_against_fixture
      (Filter
         {
           input = Full_scan { table_name = "users" };
           predicate = Exists (physical_subquery join);
         })
  in
  let user index = List.nth expected_users_rows index in
  Alcotest.(check row_list_testable)
    "every user but Dave"
    [ user 0; user 1; user 2; user 4 ]
    rows

let test_lookup_join_probes_with_an_optional_outer_attribute () =
  let outer : Plan.Physical.t =
    Relation_literal
      {
        kind =
          {
            row_kind =
              [ { name = "buyer"; kind = Optional Int64; qualifier = None } ];
            refinements = [];
          };
        rows = [ [ Scalar.Int64 2L ] ];
      }
  in
  let plan =
    lookup_join ~inner_table_name:"users"
      ~key:[ ("id", row_attribute_reference "buyer") ]
      ~inner_position:`Right outer
  in
  let _kind, rows = evaluate_against_fixture plan in
  Alcotest.(check row_list_testable)
    "buyer 2 matches Bob"
    [ Array.append [| Scalar.Int64 2L |] (List.nth expected_users_rows 1) ]
    rows

let test_lookup_join_finds_nothing_for_a_none_probe () =
  let outer : Plan.Physical.t =
    Relation_literal
      {
        kind =
          {
            row_kind =
              [ { name = "buyer"; kind = Optional Int64; qualifier = None } ];
            refinements = [];
          };
        rows = [ [ Scalar.None ] ];
      }
  in
  let plan =
    lookup_join ~inner_table_name:"users"
      ~key:[ ("id", row_attribute_reference "buyer") ]
      ~inner_position:`Right outer
  in
  let _kind, rows = evaluate_against_fixture plan in
  Alcotest.(check row_list_testable) "no match" [] rows

(* A plan that creates [loans], with the key [book_id, member_id]. Member 5's
   loans aren't next to each other in it. *)
let create_loans : Plan.Physical.t =
  let attribute name : Row.attribute =
    { name; kind = Int64; qualifier = None }
  in
  let row book_id member_id days =
    Scalar.[ Int64 book_id; Int64 member_id; Int64 days ]
  in
  Create_table
    {
      table_name = "loans";
      source =
        Relation_literal
          {
            kind =
              {
                row_kind =
                  [
                    attribute "book_id"; attribute "member_id"; attribute "days";
                  ];
                refinements =
                  [
                    Key
                      [
                        row_attribute_reference "book_id";
                        row_attribute_reference "member_id";
                      ];
                  ];
              };
            rows =
              [ row 1L 5L 10L; row 1L 6L 20L; row 2L 5L 30L; row 3L 5L 40L ];
          };
      generated_attribute = None;
    }

(* Join [outer_rows], of a wanted book and member, to [loans] by [lookup]. There's
   an index on [member_id]. Check the rows that come out, each shown as its five numbers, and the work. *)
let check_loans_found ?inner_predicate ~lookup ~key_lookups ~rows_scanned
    description outer_rows expected =
  let optional_attribute name : Row.attribute =
    { name; kind = Optional Int64; qualifier = None }
  in
  let outer : Plan.Physical.t =
    Relation_literal
      {
        kind =
          {
            row_kind =
              [ optional_attribute "book"; optional_attribute "member" ];
            refinements = [];
          };
        rows = outer_rows;
      }
  in
  let plan : Plan.Physical.t =
    Lookup_join
      {
        outer;
        inner_table_name = "loans";
        inner_qualifier = None;
        inner_predicate;
        lookup;
        inner_position = `Right;
      }
  in
  let work_counts = Work_counts.create () in
  let rows =
    with_temp_directory @@ fun directory ->
    with_environment directory @@ fun environment ->
    Storage.Engine.with_write_transaction environment (fun transaction ->
        Eval.eval_write environment transaction create_loans ignore;
        Eval.eval_write environment transaction
          (Create_index { table_name = "loans"; attribute_name = "member_id" })
          ignore);
    Storage.Engine.with_read_transaction environment (fun transaction ->
        Eval.eval_read ~work_counts environment transaction plan
          (expect_relation (fun relation -> List.of_seq relation.value)))
  in
  let expected =
    List.map
      (fun row ->
        Array.of_list (List.map (fun number -> Scalar.Int64 number) row))
      expected
  in
  Alcotest.(check row_list_testable) description expected rows;
  Alcotest.(check int) "key lookups" key_lookups work_counts.key_lookups;
  Alcotest.(check int) "rows scanned" rows_scanned work_counts.rows_scanned

let loans_key_index = key_index [ "book_id"; "member_id" ]
let book_equality = [ ("book_id", row_attribute_reference "book") ]
let member_equality = [ ("member_id", row_attribute_reference "member") ]

let by_book : Plan.Physical.lookup =
  { index = loans_key_index; equalities = book_equality }

let by_book_and_member : Plan.Physical.lookup =
  { index = loans_key_index; equalities = book_equality @ member_equality }

let by_member : Plan.Physical.lookup =
  { index = index_on "member_id"; equalities = member_equality }

(* Loans that last longer than [days]. *)
let is_longer_than days =
  expression_compare
    ~left:(expression_attribute_reference "days")
    ~operator:Greater
    ~right:(expression_literal (Scalar.Int64 days))

let test_the_start_of_the_key_finds_every_row_that_has_it () =
  check_loans_found ~lookup:by_book ~key_lookups:3 ~rows_scanned:3
    "each book's loans, in key order, and none for book 9"
    [ [ Int64 2L; Int64 0L ]; [ Int64 9L; Int64 0L ]; [ Int64 1L; Int64 0L ] ]
    [
      [ 2L; 0L; 2L; 5L; 30L ]; [ 1L; 0L; 1L; 5L; 10L ]; [ 1L; 0L; 1L; 6L; 20L ];
    ]

let test_the_whole_of_a_key_of_several_attributes_finds_one_row () =
  check_loans_found ~lookup:by_book_and_member ~key_lookups:2 ~rows_scanned:0
    "book 1's loan to member 6"
    [ [ Int64 1L; Int64 6L ]; [ Int64 2L; Int64 6L ] ]
    [ [ 1L; 6L; 1L; 6L; 20L ] ]

let test_a_none_for_any_key_attribute_finds_nothing () =
  check_loans_found ~lookup:by_book_and_member ~key_lookups:0 ~rows_scanned:0
    "no loans"
    [ [ Int64 1L; None ]; [ None; Int64 5L ] ]
    []

let test_the_inner_predicate_filters_each_row_found () =
  check_loans_found ~lookup:by_book ~key_lookups:1 ~rows_scanned:2
    ~inner_predicate:(is_longer_than 15L) "book 1's long loan"
    [ [ Int64 1L; Int64 0L ] ]
    [ [ 1L; 0L; 1L; 6L; 20L ] ]

let test_an_index_finds_every_row_with_the_value () =
  check_loans_found ~lookup:by_member ~key_lookups:7 ~rows_scanned:0
    "each member's loans, in key order, and none for member 9"
    [ [ Int64 0L; Int64 6L ]; [ Int64 0L; Int64 9L ]; [ Int64 0L; Int64 5L ] ]
    [
      [ 0L; 6L; 1L; 6L; 20L ];
      [ 0L; 5L; 1L; 5L; 10L ];
      [ 0L; 5L; 2L; 5L; 30L ];
      [ 0L; 5L; 3L; 5L; 40L ];
    ]

let test_the_inner_predicate_filters_each_row_an_index_finds () =
  check_loans_found ~lookup:by_member ~key_lookups:4 ~rows_scanned:0
    ~inner_predicate:(is_longer_than 35L) "member 5's long loan"
    [ [ Int64 0L; Int64 5L ] ]
    [ [ 0L; 5L; 3L; 5L; 40L ] ]

let () =
  Alcotest.run "eval_lookup_join"
    [
      ( "lookup join",
        [
          Alcotest.test_case
            "Left inner_position yields inner.attributes @ outer.attributes \
             rows"
            `Quick test_lookup_join_left_yields_matched_pairs;
          Alcotest.test_case "probes with an optional outer attribute" `Quick
            test_lookup_join_probes_with_an_optional_outer_attribute;
          Alcotest.test_case "finds nothing for a none probe" `Quick
            test_lookup_join_finds_nothing_for_a_none_probe;
          Alcotest.test_case "Left inner_position kind is users.* then orders.*"
            `Quick test_lookup_join_left_kind_has_inner_then_outer_attributes;
          Alcotest.test_case
            "Right inner_position yields outer.attributes @ inner.attributes \
             rows"
            `Quick test_lookup_join_right_yields_matched_pairs;
          Alcotest.test_case
            "Right inner_position kind is orders.* then users.*" `Quick
            test_lookup_join_right_kind_has_outer_then_inner_attributes;
          Alcotest.test_case "outer rows with no matching inner row drop out"
            `Quick test_lookup_join_drops_outer_rows_whose_probe_misses;
        ] );
      ( "key of several attributes",
        [
          Alcotest.test_case "the start of the key finds every row that has it"
            `Quick test_the_start_of_the_key_finds_every_row_that_has_it;
          Alcotest.test_case "the whole key finds one row" `Quick
            test_the_whole_of_a_key_of_several_attributes_finds_one_row;
          Alcotest.test_case "a none for any key attribute finds nothing" `Quick
            test_a_none_for_any_key_attribute_finds_nothing;
          Alcotest.test_case "the inner predicate filters each row found" `Quick
            test_the_inner_predicate_filters_each_row_found;
        ] );
      ( "index",
        [
          Alcotest.test_case "finds every row with the value" `Quick
            test_an_index_finds_every_row_with_the_value;
          Alcotest.test_case "the inner predicate filters each row found" `Quick
            test_the_inner_predicate_filters_each_row_an_index_finds;
        ] );
      ( "inner predicate",
        [
          Alcotest.test_case "drops rows whose inner row it rejects" `Quick
            test_lookup_join_drops_rows_the_inner_predicate_rejects;
          Alcotest.test_case "reads a bare name on both sides as the inner's"
            `Quick test_lookup_join_inner_predicate_bare_name_is_the_inner's;
          Alcotest.test_case "runs a subquery for the inner row" `Quick
            test_lookup_join_runs_a_subquery_in_the_inner_predicate;
          Alcotest.test_case "sees enclosing rows but not the outer row" `Quick
            test_lookup_join_inner_predicate_sees_enclosing_rows;
        ] );
      ( "inner qualifier",
        [
          Alcotest.test_case "renames only the inner" `Quick
            test_lookup_join_inner_qualifier_renames_only_the_inner;
          Alcotest.test_case "is the one the inner predicate uses" `Quick
            test_lookup_join_inner_predicate_uses_the_inner_qualifier;
          Alcotest.test_case "hides the table name from the inner predicate"
            `Quick test_lookup_join_inner_qualifier_hides_the_table_name;
        ] );
    ]
