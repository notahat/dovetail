(** Tests for [Text]. *)

open Dovetail_core

let test_display_width_counts_ascii_characters () =
  Alcotest.(check int) "width" 3 (Text.display_width "abc")

let test_display_width_counts_a_multi_byte_character_once () =
  Alcotest.(check int) "width" 4 (Text.display_width "café")

let test_display_width_of_nothing_is_zero () =
  Alcotest.(check int) "width" 0 (Text.display_width "")

let test_display_width_counts_an_invalid_byte_once () =
  Alcotest.(check int) "width" 3 (Text.display_width "a\xffb")

(* The characters of [text] as numbers, which Alcotest can print. *)
let code_points text = List.of_seq (Seq.map Uchar.to_int (Text.characters text))

let test_characters_decodes_each_character () =
  Alcotest.(check (list int)) "code points" [ 0x63; 0xE9 ] (code_points "cé")

let test_characters_gives_a_replacement_for_an_invalid_byte () =
  Alcotest.(check (list int))
    "code points"
    [ Uchar.to_int Uchar.rep ]
    (code_points "\xff")

let () =
  Alcotest.run "text"
    [
      ( "display_width",
        [
          Alcotest.test_case "counts ASCII characters" `Quick
            test_display_width_counts_ascii_characters;
          Alcotest.test_case "counts a multi-byte character once" `Quick
            test_display_width_counts_a_multi_byte_character_once;
          Alcotest.test_case "of nothing is zero" `Quick
            test_display_width_of_nothing_is_zero;
          Alcotest.test_case "counts an invalid byte once" `Quick
            test_display_width_counts_an_invalid_byte_once;
        ] );
      ( "characters",
        [
          Alcotest.test_case "decodes each character" `Quick
            test_characters_decodes_each_character;
          Alcotest.test_case "gives a replacement for an invalid byte" `Quick
            test_characters_gives_a_replacement_for_an_invalid_byte;
        ] );
    ]
