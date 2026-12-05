(** Tests for [Error_pointer]: showing the line of a query that holds an error,
    with a caret under the failing column. *)

open Dovetail_frontend

let render ~input ~offset =
  Format.asprintf "%t" (fun output ->
      Error_pointer.format output ~input ~offset)

let test_points_at_a_column_in_a_one_line_query () =
  Alcotest.(check string)
    "pointer" "  users;\n       ^\n"
    (render ~input:"users;" ~offset:5)

let test_points_past_the_end_when_the_input_ends_too_soon () =
  Alcotest.(check string)
    "pointer" "  (a or b\n         ^\n"
    (render ~input:"(a or b" ~offset:7)

let test_shows_only_the_line_holding_the_offset () =
  Alcotest.(check string)
    "pointer" "  project (id\n             ^\n"
    (render ~input:"users |\nproject (id\n| type" ~offset:19)

let test_points_past_the_end_of_a_line_followed_by_another () =
  Alcotest.(check string)
    "pointer" "  users |\n         ^\n"
    (render ~input:"users |\n" ~offset:7)

let test_keeps_tabs_so_the_caret_lines_up () =
  Alcotest.(check string)
    "pointer" "  \tusers;\n  \t     ^\n"
    (render ~input:"\tusers;" ~offset:6)

let test_counts_characters_not_bytes_before_the_caret () =
  Alcotest.(check string)
    "pointer" "  'é' |\n      ^\n"
    (render ~input:"'é' |" ~offset:5)

let () =
  Alcotest.run "error_pointer"
    [
      ( "format",
        [
          Alcotest.test_case "points at a column in a one-line query" `Quick
            test_points_at_a_column_in_a_one_line_query;
          Alcotest.test_case "points past the end when the input ends too soon"
            `Quick test_points_past_the_end_when_the_input_ends_too_soon;
          Alcotest.test_case "shows only the line holding the offset" `Quick
            test_shows_only_the_line_holding_the_offset;
          Alcotest.test_case "points past the end of a line followed by another"
            `Quick test_points_past_the_end_of_a_line_followed_by_another;
          Alcotest.test_case "keeps tabs so the caret lines up" `Quick
            test_keeps_tabs_so_the_caret_lines_up;
          Alcotest.test_case "counts characters, not bytes, before the caret"
            `Quick test_counts_characters_not_bytes_before_the_caret;
        ] );
    ]
