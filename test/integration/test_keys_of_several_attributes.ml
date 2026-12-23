(** End-to-end tests of tables whose key is several attributes. *)

open Test_helpers
module Frontend = Dovetail_frontend

(* What [query] prints, run by itself against [environment]. *)
let run ?(show_physical = false) environment query =
  with_captured_formatter @@ fun output ->
  Frontend.Repl.run ~show_physical environment
    ~read_line:(read_line_from_list ~output [ query ])
    ~output

(* Check that the last of [queries], run in order against one new database,
   prints [result]. *)
let check_last queries ~result =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  let outputs = List.map (run environment) queries in
  Alcotest.(check string)
    (String.concat "; " queries)
    (Printf.sprintf "> %s\n\n> " result)
    (List.nth outputs (List.length outputs - 1))

let create_loans =
  "[{book_id: int64, member_id: int64, due: string}] key {book_id, member_id} \
   | create loans"

let insert_loans =
  "{book_id, member_id, due}[(2, 1, \"May\"), (1, 2, \"June\"), (1, 1, \
   \"July\")] | insert into: loans"

let test_stores_rows_in_key_order () =
  check_last
    [ create_loans; insert_loans; "loans" ]
    ~result:
      "{book_id, member_id, due}[\n\
      \  (1, 1, \"July\"),\n\
      \  (1, 2, \"June\"),\n\
      \  (2, 1, \"May\")\n\
       ] key {book_id, member_id}"

let test_the_written_order_decides_the_stored_order () =
  check_last
    [
      "{book_id, member_id}[(2, 1), (1, 2), (1, 1)] key {member_id, book_id} | \
       create loans";
      "loans";
    ]
    ~result:
      "{book_id, member_id}[\n\
      \  (1, 1),\n\
      \  (2, 1),\n\
      \  (1, 2)\n\
       ] key {member_id, book_id}"

let test_refuses_a_row_whose_whole_key_repeats () =
  check_last
    [
      create_loans;
      insert_loans;
      "{book_id: 1, member_id: 2, due: \"August\"} | insert into: loans";
    ]
    ~result:
      "error: insert: into \"loans\": row with book_id = 1, member_id = 2 \
       already exists"

let test_two_strings_do_not_run_together () =
  check_last
    [
      "[{country: string, city: string}] key {country, city} | create places";
      "{country, city}[(\"ab\", \"c\"), (\"a\", \"bc\"), (\"\", \"abc\"), \
       (\"abc\", \"\")] | insert into: places";
      "places";
    ]
    ~result:
      "{country, city}[\n\
      \  (\"\",    \"abc\"),\n\
      \  (\"a\",   \"bc\"),\n\
      \  (\"ab\",  \"c\"),\n\
      \  (\"abc\", \"\")\n\
       ] key {country, city}"

let test_refuses_a_key_too_long_to_store () =
  let long = String.make 300 'x' in
  check_last
    [
      "[{country: string, city: string}] key {country, city} | create places";
      Printf.sprintf "{country: \"%s\", city: \"%s\"} | insert into: places"
        long long;
    ]
    ~result:
      "error: insert: into \"places\": key \"country\", \"city\" is too long; \
       a key can take up at most 511 bytes when stored"

let test_generates_part_of_a_key () =
  check_last
    [
      "[{shelf: int64, id: uuid, title: string}] key {shelf, id} | create \
       copies, generate: id";
      "{shelf, title}[(2, \"Mort\"), (1, \"Mort\"), (1, \"Mort\")] | insert \
       into: copies";
      "copies | project shelf, title";
    ]
    ~result:
      "{shelf, title}[\n  (1, \"Mort\"),\n  (1, \"Mort\"),\n  (2, \"Mort\")\n]"

let test_refuses_each_optional_attribute_in_the_key () =
  check_last
    [
      "[{id: int64, book_id: int64?, member_id: int64?}] key {id, book_id, \
       member_id} | create loans";
    ]
    ~result:
      "error: create: \"loans\": key \"book_id\" is int64?; a stored key can't \
       be optional\n\
       error: create: \"loans\": key \"member_id\" is int64?; a stored key \
       can't be optional"

(* Check that [query], run on [loans], prints [result], and that its plan
   includes [operator]. *)
let check_loans query ~operator ~result =
  check_last [ create_loans; insert_loans; query ] ~result;
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  List.iter
    (fun query -> ignore (run environment query))
    [ create_loans; insert_loans ];
  let plan = run ~show_physical:true environment query in
  if not (contains_substring plan operator) then
    Alcotest.failf "%s: expected the plan to contain %S\n--- output ---\n%s"
      query operator plan

let lookup = "Key_lookup(loans, book_id=1, member_id=2)"
let found = "{due}[\n  (\"June\")\n]"

let test_looks_up_the_whole_key () =
  List.iter
    (check_loans ~operator:lookup ~result:found)
    [
      "loans | restrict book_id = 1 and member_id = 2 | project due";
      "loans | restrict member_id = 2 and 1 = loans.book_id | project due";
      "loans | restrict book_id = 1 | restrict member_id = 2 | project due";
      "loans | restrict book_id = 1 and due = \"June\" and member_id = 2 | \
       project due";
      "(loans as l) | restrict l.book_id = 1 and member_id = 2 | project due";
    ]

let test_checks_a_key_attribute_given_two_values () =
  check_loans
    "loans | restrict book_id = 1 and member_id = 2 and book_id = 2 | project \
     due"
    ~operator:lookup ~result:"{due: string}[]"

let test_reads_the_whole_table_for_part_of_the_key () =
  check_loans "loans | restrict book_id = 1 | project due"
    ~operator:"Full_scan(loans)"
    ~result:"{due}[\n  (\"July\"),\n  (\"June\")\n]"

let test_joins_on_the_whole_key () =
  check_loans
    "{book, member}[(1, 2), (2, 2)] | join loans, on: book = book_id and \
     member = member_id | project book, member, due"
    ~operator:"Hash_join(left_join=book, right_join=book_id)"
    ~result:"{book, member, due}[\n  (1, 2, \"June\")\n]"

let () =
  Alcotest.run "keys_of_several_attributes"
    [
      ( "keys of several attributes",
        [
          Alcotest.test_case "stores rows in key order" `Quick
            test_stores_rows_in_key_order;
          Alcotest.test_case "the written order decides the stored order" `Quick
            test_the_written_order_decides_the_stored_order;
          Alcotest.test_case "refuses a row whose whole key repeats" `Quick
            test_refuses_a_row_whose_whole_key_repeats;
          Alcotest.test_case "two strings don't run together" `Quick
            test_two_strings_do_not_run_together;
          Alcotest.test_case "refuses a key too long to store" `Quick
            test_refuses_a_key_too_long_to_store;
          Alcotest.test_case "generates part of a key" `Quick
            test_generates_part_of_a_key;
          Alcotest.test_case "refuses each optional attribute in the key" `Quick
            test_refuses_each_optional_attribute_in_the_key;
          Alcotest.test_case "joins on the whole key" `Quick
            test_joins_on_the_whole_key;
          Alcotest.test_case "looks up the whole key" `Quick
            test_looks_up_the_whole_key;
          Alcotest.test_case "checks a key attribute given two values" `Quick
            test_checks_a_key_attribute_given_two_values;
          Alcotest.test_case "reads the whole table for part of the key" `Quick
            test_reads_the_whole_table_for_part_of_the_key;
        ] );
    ]
