(** End-to-end tests of [uuid] values in queries: writing, storing, comparing
    and showing them. *)

open Test_helpers
module Frontend = Dovetail_frontend

let early = "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f"
let late = "f0000000-7a3b-7c1d-9e2f-4a5b6c7d8e9f"

(* What [queries] print on [surface], against a [badges] table with two
   badges, whose codes are [early] and [late]. *)
let run_queries ?surface queries =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  let run ?surface ~output lines =
    Frontend.Repl.run ?surface environment
      ~read_line:(read_line_from_list ~output lines)
      ~output
  in
  let (_ : string) =
    with_captured_formatter @@ fun output ->
    run ~output
      [
        "[{id: int64, code: uuid, old_code: uuid?}] key {id} | create badges";
        Printf.sprintf
          "{id, code, old_code: uuid?}[(1, %s, none), (2, %s, %s)] | insert \
           into: badges"
          early late early;
      ]
  in
  with_captured_formatter @@ fun output -> run ?surface ~output queries

let check_query query ~result =
  Alcotest.(check string)
    query
    (Printf.sprintf "> %s\n\n> " result)
    (run_queries [ query ])

let test_stores_uuids () =
  check_query "badges"
    ~result:
      (Printf.sprintf
         "{id, code, old_code: uuid?}[\n\
         \  (1, %s, none),\n\
         \  (2, %s, %s)\n\
          ] key {id}"
         early late early)

let test_shows_the_type () =
  check_query "badges | type"
    ~result:"[{id: int64, code: uuid, old_code: uuid?}] key {id}"

let test_finds_a_row_by_uuid () =
  check_query
    (Printf.sprintf "badges | restrict code = %s | project id" late)
    ~result:"{id}[\n  (2)\n] key {id}"

let test_ignores_case () =
  check_query
    (Printf.sprintf "badges | restrict code = %s | project id"
       (String.uppercase_ascii late))
    ~result:"{id}[\n  (2)\n] key {id}"

let test_orders_uuids () =
  check_query
    (Printf.sprintf "badges | restrict code > %s | project id" early)
    ~result:"{id}[\n  (2)\n] key {id}"

let test_does_not_compare_a_uuid_with_a_string () =
  check_query
    (Printf.sprintf "badges | restrict code = \"%s\"" early)
    ~result:
      (Printf.sprintf
         "error: restrict: can't compare `code` (uuid) with `\"%s\"` (string)"
         early)

let test_shows_uuids_in_sql () =
  Alcotest.(check string)
    "SQL table"
    (String.concat "\n"
       [
         "sql>                  code                 ";
         "--------------------------------------";
         " " ^ early ^ " ";
         "(1 row)";
         "";
         "sql> ";
       ])
    (run_queries ~surface:`Sql [ "SELECT code FROM badges WHERE id = 1;" ])

let () =
  Alcotest.run "uuids"
    [
      ( "uuids",
        [
          Alcotest.test_case "are stored and read back" `Quick test_stores_uuids;
          Alcotest.test_case "have a type" `Quick test_shows_the_type;
          Alcotest.test_case "can be looked for" `Quick test_finds_a_row_by_uuid;
          Alcotest.test_case "can be written in upper case" `Quick
            test_ignores_case;
          Alcotest.test_case "are ordered" `Quick test_orders_uuids;
          Alcotest.test_case "don't compare with strings" `Quick
            test_does_not_compare_a_uuid_with_a_string;
          Alcotest.test_case "show in SQL" `Quick test_shows_uuids_in_sql;
        ] );
    ]
