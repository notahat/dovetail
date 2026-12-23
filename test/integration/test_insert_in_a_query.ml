(** End-to-end tests of inserts in the middle of a query.

    An insert yields the rows it wrote, so any operator can have one as its
    input. These tests check that the insert still runs, and runs once, wherever
    it sits. Running twice would fail with a key collision. *)

open Test_helpers
module Frontend = Dovetail_frontend

(* An insert of one order, whose user is Alice. *)
let insert_order =
  "{id: 9, user_id: 1, description: \"Pretzel\", amount: 4} | insert into: \
   orders"

(* What [queries] print, with the physical plans if [show_physical], run in
   one session against the standard fixture and an empty [receipts] table. *)
let run_queries ?(show_physical = false) queries =
  with_fixture_environment @@ fun environment ->
  let run ~show_physical ~output lines =
    Frontend.Repl.run ~show_physical environment
      ~read_line:(read_line_from_list ~output lines)
      ~output
  in
  let (_ : string) =
    with_captured_formatter @@ fun output ->
    run ~show_physical:false ~output
      [ "[{id: int64}] key {id} | create receipts" ]
  in
  with_captured_formatter @@ fun output -> run ~show_physical ~output queries

let check_contains label output expected =
  if not (contains_substring output expected) then
    Alcotest.failf "%s: expected output to contain %S\n--- output ---\n%s" label
      expected output

(* Check that [query] prints [result], and then that [orders] has the new
   order if [is_order_written]. *)
let check_query ?(is_order_written = true) query ~result =
  let orders_after =
    if is_order_written then "{id}[\n  (9)\n] key {id}"
    else "{id: int64}[] key {id}"
  in
  Alcotest.(check string)
    query
    (Printf.sprintf "> %s\n\n> %s\n\n> " result orders_after)
    (run_queries [ query; "orders | restrict id > 6 | project id" ])

let test_restrict_after_an_insert () =
  check_query
    (insert_order ^ " | restrict amount = 4 | project id")
    ~result:"{id}[\n  (9)\n] key {id}"

(* A restrict on the key is a key lookup over a table. Over an insert it has to
   filter the rows written, not look the key up in the table. *)
let test_restrict_on_the_key_after_an_insert () =
  check_query
    (insert_order ^ " | restrict id = 9 | project id")
    ~result:"{id}[\n  (9)\n] key {id}";
  check_query
    (insert_order ^ " | restrict id = 1 | project id")
    ~result:"{id: int64}[] key {id}"

let test_restrict_that_keeps_nothing_still_inserts () =
  check_query
    (insert_order ^ " | project id | restrict false")
    ~result:"{id: int64}[] key {id}"

(* [type] reports what a query would yield without running it. *)
let test_type_does_not_insert () =
  check_query
    (insert_order ^ " | project id | type")
    ~result:"[{id: int64}] key {id}" ~is_order_written:false

(* One query for each side of each physical join, with the operator's name to
   check that the query still gets that join. *)
let test_insert_on_either_side_of_a_join () =
  List.iter
    (fun (operator, query, result) ->
      check_contains "the plan has the join"
        (run_queries ~show_physical:true [ query ])
        (operator ^ "(");
      check_query query ~result)
    [
      ( "Key_lookup_join",
        Printf.sprintf
          "(%s) | join users, on: users.id = user_id | project name, \
           description"
          insert_order,
        "{name, description}[\n  (\"Alice\", \"Pretzel\")\n]" );
      ( "Key_lookup_join",
        Printf.sprintf
          "users | join (%s), on: users.id = user_id | project name, \
           description"
          insert_order,
        "{name, description}[\n  (\"Alice\", \"Pretzel\")\n]" );
      ( "Hash_join",
        Printf.sprintf
          "(%s) | join [{snack: \"Pretzel\"}], on: snack = description | \
           project snack, user_id"
          insert_order,
        "{snack, user_id}[\n  (\"Pretzel\", 1)\n]" );
      ( "Hash_join",
        Printf.sprintf
          "[{snack: \"Pretzel\"}] | join (%s), on: snack = description | \
           project snack, user_id"
          insert_order,
        "{snack, user_id}[\n  (\"Pretzel\", 1)\n]" );
      ( "Nested_loop_join",
        Printf.sprintf
          "(%s) | join users, on: users.id < amount | project name, description"
          insert_order,
        "{name, description}[\n\
        \  (\"Alice\", \"Pretzel\"),\n\
        \  (\"Bob\",   \"Pretzel\"),\n\
        \  (\"Carol\", \"Pretzel\")\n\
         ]" );
      ( "Nested_loop_join",
        Printf.sprintf
          "users | join (%s), on: users.id < amount | project name, description"
          insert_order,
        "{name, description}[\n\
        \  (\"Alice\", \"Pretzel\"),\n\
        \  (\"Bob\",   \"Pretzel\"),\n\
        \  (\"Carol\", \"Pretzel\")\n\
         ]" );
    ]

(* A join with an empty side has no rows, however much the other side has, so
   an evaluator could skip the other side. *)
let test_insert_beside_an_empty_relation_still_inserts () =
  List.iter
    (fun query ->
      check_query
        (query ^ " | project description")
        ~result:"{description: string}[]")
    [
      Printf.sprintf "users | restrict false | cross (%s)" insert_order;
      Printf.sprintf "(%s) | cross (users | restrict false)" insert_order;
      Printf.sprintf
        "users | restrict false | project name | join (%s), on: name = \
         description"
        insert_order;
      Printf.sprintf
        "(%s) | join (users | restrict false | project name), on: name = \
         description"
        insert_order;
      Printf.sprintf "users | restrict false | join (%s), on: users.id < amount"
        insert_order;
      Printf.sprintf
        "(%s) | join (users | restrict false), on: users.id < amount"
        insert_order;
    ]

let test_an_insert_feeds_another () =
  check_query
    (insert_order ^ " | project id | insert into: receipts")
    ~result:"{id}[\n  (9)\n] key {id}";
  check_contains "the second table has the row"
    (run_queries
       [ insert_order ^ " | project id | insert into: receipts"; "receipts" ])
    "\n\n> {id}[\n  (9)\n] key {id}"

let test_a_failed_second_insert_undoes_the_first () =
  check_query
    (insert_order
   ^ " | project id | cross [{copy: 1}, {copy: 2}] | project id | insert into: \
      receipts")
    ~result:"error: insert: into \"receipts\": row with id = 9 already exists"
    ~is_order_written:false

let () =
  Alcotest.run "insert_in_a_query"
    [
      ( "one input",
        [
          Alcotest.test_case "restrict filters the rows written" `Quick
            test_restrict_after_an_insert;
          Alcotest.test_case "restrict on the key filters the rows written"
            `Quick test_restrict_on_the_key_after_an_insert;
          Alcotest.test_case "restrict that keeps nothing still inserts" `Quick
            test_restrict_that_keeps_nothing_still_inserts;
          Alcotest.test_case "type doesn't insert" `Quick
            test_type_does_not_insert;
        ] );
      ( "joins",
        [
          Alcotest.test_case "an insert on either side of a join runs once"
            `Quick test_insert_on_either_side_of_a_join;
          Alcotest.test_case "an insert beside an empty relation still runs"
            `Quick test_insert_beside_an_empty_relation_still_inserts;
        ] );
      ( "two inserts",
        [
          Alcotest.test_case "an insert feeds another" `Quick
            test_an_insert_feeds_another;
          Alcotest.test_case "a failed second insert undoes the first" `Quick
            test_a_failed_second_insert_undoes_the_first;
        ] );
    ]
