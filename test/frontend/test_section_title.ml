(** Tests for [Section_title]. *)

open Dovetail_frontend
open Test_helpers

let test_prints_plain_text_by_default () =
  Alcotest.(check string)
    "no escape codes" "== Result ==\n"
    (with_captured_formatter (fun output -> Section_title.print output "Result"))

let test_prints_bold_cyan_when_styling_is_enabled () =
  Alcotest.(check string)
    "reset before the end of the line" "\027[1;36m== Result ==\027[0m\n"
    (with_captured_formatter (fun output ->
         Section_title.enable_styling output;
         Section_title.print output "Result"))

let () =
  Alcotest.run "section_title"
    [
      ( "print",
        [
          Alcotest.test_case "prints plain text by default" `Quick
            test_prints_plain_text_by_default;
          Alcotest.test_case "prints bold cyan when styling is enabled" `Quick
            test_prints_bold_cyan_when_styling_is_enabled;
        ] );
    ]
