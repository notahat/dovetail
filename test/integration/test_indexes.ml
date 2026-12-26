(** End-to-end tests that indexes make queries read less, and never change what
    they give. *)

open Test_helpers
module Frontend = Dovetail_frontend

let run ?(show_physical = false) ?surface environment query =
  with_captured_formatter @@ fun output ->
  Frontend.Repl.run ~show_physical ?surface environment
    ~read_line:(read_line_from_list ~output [ query ])
    ~output

(* Runs a command that must not fail. *)
let run_command environment command =
  let output = run environment command in
  if contains_substring output "error" then
    Alcotest.failf "%s\n%s" command output

(* The text of a value for an attribute that's missing in a quarter of rows. *)
let random_phone () =
  match Random.int 4 with 0 -> "none" | digit -> Printf.sprintf "\"%d\"" digit

(* Runs [body] on a database with [customers], keyed by [id], and [orders],
   keyed by [shop] and then [number]. Many rows share a value. *)
let with_shops body =
  Random.init 1;
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  let customers =
    List.init 30 (fun id ->
        Printf.sprintf "(%d, %d, %s)" id (Random.int 5) (random_phone ()))
  in
  let orders =
    List.init 80 (fun number ->
        Printf.sprintf "(%d, %d, %d, %d)" (Random.int 4) number (Random.int 30)
          (Random.int 6))
  in
  run_command environment
    (Printf.sprintf "{id, country, phone}[%s] key {id} | create customers"
       (String.concat ", " customers));
  run_command environment
    (Printf.sprintf
       "{shop, number, customer_id, status}[%s] key {shop, number} | create \
        orders"
       (String.concat ", " orders));
  body environment

let index_commands =
  [
    "index customers, on: country";
    "index customers, on: phone";
    "index orders, on: customer_id";
    "index orders, on: status";
    "index orders, on: number";
  ]

let pick choices = List.nth choices (Random.int (List.length choices))

let random_condition table_name =
  match table_name with
  | "customers" ->
      pick
        [
          Printf.sprintf "customers.id %s %d"
            (pick [ "="; ">" ])
            (Random.int 30);
          Printf.sprintf "customers.country %s %d"
            (pick [ "="; "="; "<" ])
            (Random.int 5);
          "customers.phone = " ^ random_phone ();
        ]
  | _ ->
      Printf.sprintf "orders.%s %s %d"
        (pick [ "shop"; "number"; "customer_id"; "status"; "status" ])
        (pick [ "="; "="; "="; ">" ])
        (Random.int 8)

let random_conditions table_name =
  List.init (1 + Random.int 3) (fun _ -> random_condition table_name)
  |> String.concat " and "

let random_query () =
  let orders = "orders | restrict " ^ random_conditions "orders" in
  match Random.int 6 with
  | 0 -> orders
  | 1 -> "customers | restrict " ^ random_conditions "customers"
  | 2 ->
      Printf.sprintf
        "%s | join customers, on: customer_id = customers.id and %s" orders
        (random_condition "customers")
  | 3 ->
      Printf.sprintf
        "customers | restrict %s | join (%s), on: customers.id = customer_id"
        (random_conditions "customers")
        (pick [ "orders"; "orders | restrict status <> 2"; orders ])
  | 4 ->
      Printf.sprintf
        "customers | restrict exists(%s and orders.customer_id = customers.id)"
        orders
  | _ ->
      Printf.sprintf "customers | restrict id in (%s | project customer_id)"
        orders

(* The lines of [query]'s result, sorted, since an index can change the order
   rows come in. The last row has no comma, so commas are left out. *)
let result_lines environment query =
  let output = run environment query in
  if contains_substring output "error" then Alcotest.failf "%s\n%s" query output;
  String.split_on_char '\n' output
  |> List.map (fun line ->
      if String.ends_with ~suffix:"," line then
        String.sub line 0 (String.length line - 1)
      else line)
  |> List.sort String.compare

let test_queries_give_the_same_rows_with_indexes () =
  with_shops @@ fun environment ->
  let queries = List.init 500 (fun _ -> random_query ()) in
  let results_before = List.map (result_lines environment) queries in
  List.iter (run_command environment) index_commands;
  List.iter2
    (fun query result_before ->
      Alcotest.(check (list string))
        query result_before
        (result_lines environment query))
    queries results_before;
  (* The test would pass for the wrong reason if no query used an index. *)
  let plans = List.map (run ~show_physical:true environment) queries in
  let count_plans_with text =
    List.length (List.filter (fun plan -> contains_substring plan text) plans)
  in
  Alcotest.(check bool)
    "many scans use an index" true
    (count_plans_with "Index_scan(customers, index"
     + count_plans_with "Index_scan(orders, index"
    > 150);
  Alcotest.(check bool)
    "many joins use an index" true
    (count_plans_with "Lookup_join(inner=orders, index" > 50)

let check_plan ?surface environment query expected =
  let output = run ~show_physical:true ?surface environment query in
  List.iter
    (fun text ->
      if not (contains_substring output text) then
        Alcotest.failf "%s: expected %S\n--- output ---\n%s" query text output)
    expected

let with_loans body =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  List.iter (run_command environment)
    [
      "{id, member, note}[(1, \"ada\", \"late\"), (2, \"bob\", none), (3, \
       \"ada\", none), (4, \"cyd\", \"lost\"), (5, \"dan\", \"torn\"), (6, \
       \"eve\", \"kept\")] key {id} | create loans";
      "index loans, on: member";
      "index loans, on: note";
    ];
  body environment

let test_a_restrict_reads_only_the_rows_it_wants () =
  with_loans @@ fun environment ->
  check_plan environment "loans | restrict member = \"ada\""
    [
      "Index_scan(loans, index member=\"ada\")";
      "rows scanned: 0, key lookups: 2,";
    ];
  check_plan environment "loans | restrict note = none"
    [ "Index_scan(loans, index note=none)"; "rows scanned: 0, key lookups: 2," ]

(* Only the first loan is before 2, and only the last is by cyd. *)
let test_a_restrict_uses_the_index_that_takes_the_fewest_reads () =
  with_loans @@ fun environment ->
  check_plan environment "loans | restrict id > 1 and member = \"cyd\""
    [
      "Index_scan(loans, index member=\"cyd\")";
      "rows scanned: 0, key lookups: 1,";
    ];
  check_plan environment "loans | restrict id < 2 and member = \"ada\""
    [ "Index_scan(loans, key id<2)"; "rows scanned: 1, key lookups: 0," ]

(* Reading the three open loans through the index takes more reads than reading
   all four, but the first of them is enough for [exists]. *)
let test_an_index_that_finds_most_rows_is_only_used_in_a_subquery () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  List.iter (run_command environment)
    [
      "{id, open}[(1, false), (2, true), (3, true), (4, true)] key {id} | \
       create loans";
      "index loans, on: open";
    ];
  check_plan environment "loans | restrict open = true"
    [ "Full_scan(loans)"; "rows scanned: 4, key lookups: 0," ];
  check_plan environment "exists(loans | restrict open = true)"
    [ "Index_scan(loans, index open=true)"; "rows scanned: 0, key lookups: 1," ]

let test_a_new_row_is_found_through_the_index () =
  with_loans @@ fun environment ->
  run_command environment
    "{id: 7, member: \"ada\", note: \"new\"} | insert into: loans";
  check_plan environment "loans | restrict member = \"ada\""
    [ "(7, \"ada\", \"new\")"; "key lookups: 3," ]

let test_sql_uses_the_index () =
  with_loans @@ fun environment ->
  check_plan ~surface:`Sql environment
    "SELECT id FROM loans WHERE member = 'ada'"
    [ "Index_scan(loans, index member=\"ada\")"; "key lookups: 2," ]

(* One lookup finds ada, one searches the index, and two find ada's loans. *)
let test_a_join_reads_only_the_rows_that_match () =
  with_loans @@ fun environment ->
  run_command environment
    "{name}[(\"ada\"), (\"bob\"), (\"cyd\")] key {name} | create members";
  let expected =
    [
      "Lookup_join(inner=loans, index member=";
      "rows scanned: 0, key lookups: 4,";
    ]
  in
  check_plan environment
    "members | restrict name = \"ada\" | join loans, on: name = member" expected;
  check_plan ~surface:`Sql environment
    "SELECT id FROM members JOIN loans ON name = member WHERE name = 'ada'"
    expected

(* Both sides have a condition. The index on [note] finds the one loan that could
   match, so the join mustn't look up every member's loans instead. *)
let test_a_join_reads_a_few_rows_found_by_another_index () =
  with_loans @@ fun environment ->
  run_command environment
    "{name, active}[(\"ada\", true), (\"bob\", true), (\"cyd\", true)] key \
     {name} | create members";
  check_plan environment
    "members | restrict active = true | join (loans | restrict note = \
     \"lost\"), on: name = member"
    [
      "Lookup_join(inner=members, key name=member";
      "Index_scan(loans, index note=\"lost\")";
      "rows scanned: 0, key lookups: 2,";
    ]

let () =
  Alcotest.run "indexes"
    [
      ( "indexes",
        [
          Alcotest.test_case "queries give the same rows with indexes" `Quick
            test_queries_give_the_same_rows_with_indexes;
          Alcotest.test_case "a restrict reads only the rows it wants" `Quick
            test_a_restrict_reads_only_the_rows_it_wants;
          Alcotest.test_case
            "a restrict uses the index that takes the fewest reads" `Quick
            test_a_restrict_uses_the_index_that_takes_the_fewest_reads;
          Alcotest.test_case
            "an index that finds most rows is only used in a subquery" `Quick
            test_an_index_that_finds_most_rows_is_only_used_in_a_subquery;
          Alcotest.test_case "a new row is found through the index" `Quick
            test_a_new_row_is_found_through_the_index;
          Alcotest.test_case "SQL uses the index" `Quick test_sql_uses_the_index;
          Alcotest.test_case "a join reads only the rows that match" `Quick
            test_a_join_reads_only_the_rows_that_match;
          Alcotest.test_case "a join reads a few rows found by another index"
            `Quick test_a_join_reads_a_few_rows_found_by_another_index;
        ] );
    ]
