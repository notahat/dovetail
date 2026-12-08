(* The semantic tag around each section title, which [Format] ignores unless
   [enable_styling] has told it how to show one. Matches the tag in [print]'s
   format string. *)
let title_tag = Format.String_tag "section_title"

let print output title =
  Format.fprintf output "@{<section_title>== %s ==@}@\n" title

(* ANSI escape codes. *)
let bold_cyan = "\027[1;36m"
let reset = "\027[0m"

(* [Format] doesn't count the text that mark functions return as part of the
   line's width, so the escape codes don't affect line breaking. Other tags
   keep the behaviour they had. *)
let enable_styling output =
  let original = Format.pp_get_formatter_stag_functions output () in
  Format.pp_set_formatter_stag_functions output
    {
      original with
      mark_open_stag =
        (fun tag ->
          if tag = title_tag then bold_cyan else original.mark_open_stag tag);
      mark_close_stag =
        (fun tag ->
          if tag = title_tag then reset else original.mark_close_stag tag);
    };
  Format.pp_set_mark_tags output true
