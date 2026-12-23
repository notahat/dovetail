(** End-to-end tests of restricts that read only a range of a table's rows. *)

open Test_helpers
module Frontend = Dovetail_frontend

let run ?(show_physical = false) ?surface environment query =
  with_captured_formatter @@ fun output ->
  Frontend.Repl.run ~show_physical ?surface environment
    ~read_line:(read_line_from_list ~output [ query ])
    ~output

(* Run [body] on a database with a [books] table keyed by [id], and a [loans]
   table keyed by [{book_id, member_id}]. *)
let with_library body =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  List.iter
    (fun query -> ignore (run environment query))
    [
      "{id, title}[(1, \"Mort\"), (2, \"Kindred\"), (3, \"Emma\"), (4, \
       \"Dune\")] key {id} | create books";
      "{book_id, member_id, due}[(1, 1, \"May\"), (1, 2, \"June\"), (1, 3, \
       \"July\"), (2, 1, \"May\"), (3, 2, \"June\")] key {book_id, member_id} \
       | create loans";
    ];
  body environment

(* Check that [query]'s plan includes [operator], and that it scans
   [rows_scanned] rows. *)
let check_plan ?surface environment query ~operator ~rows_scanned =
  let output = run ~show_physical:true ?surface environment query in
  List.iter
    (fun expected ->
      if not (contains_substring output expected) then
        Alcotest.failf "%s: expected output to contain %S\n--- output ---\n%s"
          query expected output)
    [ operator; Printf.sprintf "rows scanned: %d," rows_scanned ]

let check_result environment query ~result =
  Alcotest.(check string)
    query
    (Printf.sprintf "> %s\n\n> " result)
    (run environment query)

let test_part_of_a_key_reads_only_its_rows () =
  with_library @@ fun environment ->
  let query = "loans | restrict book_id = 1 | project member_id" in
  check_plan environment query ~operator:"Key_range_scan(loans, book_id=1)"
    ~rows_scanned:3;
  check_result environment query
    ~result:"{member_id}[\n  (1),\n  (2),\n  (3)\n]"

let test_limits_follow_the_values () =
  with_library @@ fun environment ->
  let query =
    "loans | restrict 3 > member_id and book_id = 1 and due = \"June\" and \
     member_id >= 1 | project member_id"
  in
  check_plan environment query
    ~operator:"Key_range_scan(loans, book_id=1, member_id>=1, member_id<3)"
    ~rows_scanned:2;
  check_result environment query ~result:"{member_id}[\n  (2)\n]"

let test_limits_on_a_key_of_one_attribute () =
  with_library @@ fun environment ->
  let query = "books | restrict id > 1 | restrict id <= 3 | project title" in
  check_plan environment query ~operator:"Key_range_scan(books, id>1, id<=3)"
    ~rows_scanned:2;
  check_result environment query
    ~result:"{title}[\n  (\"Kindred\"),\n  (\"Emma\")\n]"

let test_limits_that_no_row_can_meet () =
  with_library @@ fun environment ->
  check_plan environment "books | restrict id > 3 and id < 2"
    ~operator:"Key_range_scan(books, id>3, id<2)" ~rows_scanned:0;
  check_plan environment "books | restrict id > 9223372036854775807"
    ~operator:"Key_range_scan(books, id>9223372036854775807)" ~rows_scanned:0

let test_a_later_attribute_alone_reads_the_whole_table () =
  with_library @@ fun environment ->
  check_plan environment "loans | restrict member_id = 2"
    ~operator:"Full_scan(loans)" ~rows_scanned:5

let test_sql_reads_a_range () =
  with_library @@ fun environment ->
  check_plan ~surface:`Sql environment
    "SELECT due FROM loans AS l WHERE l.book_id = 1;"
    ~operator:"Key_range_scan(loans, book_id=1)" ~rows_scanned:3

(* With more books than loans, looking up each loan's book takes less work than
   reading the books. *)
let test_a_join_still_looks_rows_up_by_key () =
  with_library @@ fun environment ->
  ignore
    (run environment
       "{id, title}[(5, \"Emma\"), (6, \"Emma\"), (7, \"Emma\"), (8, \
        \"Emma\"), (9, \"Emma\")] | insert into: books");
  let query =
    "loans | join books, on: book_id = id | restrict id > 1 and book_id < 3 | \
     project title, member_id"
  in
  check_plan environment query
    ~operator:
      "Key_lookup_join(inner=books, outer_key=book_id, inner_position=Right, \
       inner_predicate=id > 1)\n\
      \    Key_range_scan(loans, book_id<3)"
    ~rows_scanned:4;
  check_result environment query
    ~result:"{title, member_id}[\n  (\"Kindred\", 1)\n]"

let test_both_sides_of_another_join_read_ranges () =
  with_library @@ fun environment ->
  let query =
    "(loans as a) | join (loans as b), on: a.member_id = b.member_id and \
     a.book_id = 1 and b.book_id = 2 | project a.due"
  in
  check_plan environment query ~operator:"Hash_join" ~rows_scanned:4;
  check_result environment query ~result:"{due}[\n  (\"May\")\n]"

let test_a_subquery_reads_a_range () =
  with_library @@ fun environment ->
  let query =
    "books | restrict id in (loans | restrict book_id >= 2 | project book_id) \
     | project title"
  in
  check_plan environment query ~operator:"Key_range_scan(loans, book_id>=2)"
    ~rows_scanned:6;
  check_result environment query
    ~result:"{title}[\n  (\"Kindred\"),\n  (\"Emma\")\n]"

(* [exists] stops at its first match, so the four books read 1, 2, 3 and 3
   loans. *)
let test_a_subquery_with_an_enclosing_row_reads_a_range () =
  with_library @@ fun environment ->
  let query =
    "books | restrict exists (loans | restrict book_id = 1 and member_id = \
     books.id) | project title"
  in
  check_plan environment query
    ~operator:
      "Filter(member_id = books.id)\n        Key_range_scan(loans, book_id=1)"
    ~rows_scanned:13;
  check_result environment query
    ~result:"{title}[\n  (\"Mort\"),\n  (\"Kindred\"),\n  (\"Emma\")\n]"

(* The first row inserted, [(2, 1)], is in the range being read, and after the
   first row read. Reading it too would try to insert [(1, 2)] again, and
   fail. *)
let test_an_insert_does_not_read_its_own_rows () =
  with_library @@ fun environment ->
  ignore
    (run environment
       "{first, second}[(1, 2), (2, 9)] key {first, second} | create pairs");
  let output =
    run ~show_physical:true environment
      "pairs | restrict first >= 1 | project (second as first), (first as \
       second) | insert into: pairs"
  in
  List.iter
    (fun expected ->
      Alcotest.(check bool) expected true (contains_substring output expected))
    [
      "Key_range_scan(pairs, first>=1)";
      "[\n  (2, 1),\n  (9, 2)\n]";
      "rows scanned: 2,";
    ]

let () =
  Alcotest.run "key_ranges"
    [
      ( "key ranges",
        [
          Alcotest.test_case "part of a key reads only its rows" `Quick
            test_part_of_a_key_reads_only_its_rows;
          Alcotest.test_case "limits follow the values" `Quick
            test_limits_follow_the_values;
          Alcotest.test_case "limits on a key of one attribute" `Quick
            test_limits_on_a_key_of_one_attribute;
          Alcotest.test_case "limits that no row can meet" `Quick
            test_limits_that_no_row_can_meet;
          Alcotest.test_case "a later attribute alone reads the whole table"
            `Quick test_a_later_attribute_alone_reads_the_whole_table;
          Alcotest.test_case "SQL reads a range" `Quick test_sql_reads_a_range;
          Alcotest.test_case "a join still looks rows up by key" `Quick
            test_a_join_still_looks_rows_up_by_key;
          Alcotest.test_case "both sides of another join read ranges" `Quick
            test_both_sides_of_another_join_read_ranges;
          Alcotest.test_case "a subquery reads a range" `Quick
            test_a_subquery_reads_a_range;
          Alcotest.test_case "a subquery with an enclosing row reads a range"
            `Quick test_a_subquery_with_an_enclosing_row_reads_a_range;
          Alcotest.test_case "an insert does not read its own rows" `Quick
            test_an_insert_does_not_read_its_own_rows;
        ] );
    ]
