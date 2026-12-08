(** End-to-end doctest verification for the project's markdown.

    Each markdown path in [verified_files] is parsed for REPL sessions, run
    through {!Repl.run} against a fresh demo-data-seeded environment, and
    asserted to match its documented expected output. The seeding goes through
    the public DDL/DML surface (the same path the [--demo-data] flag exercises
    at the binary), so a regression in DDL or DML lands as a doctest failure
    here rather than passing silently against a low-level-seeded fixture. *)

open Test_helpers

(** Markdown files that participate in doctest verification: the user-facing
    tutorial and the top-level README. Each must also be listed in the [(deps)]
    of [test/integration/dune], which copies it into the build tree. The other
    docs are excluded: their examples describe the language rather than
    transcribe sessions. *)
let verified_files = [ "../../docs/tutorial.md"; "../../README.md" ]

(** Verify one markdown file end to end: spin up a fresh environment, seed the
    demo tables, hand both off to {!Doctest.verify_file}, fail with a
    descriptive error on any mismatch. *)
let verify_one markdown_path () =
  with_demo_seeded_environment @@ fun environment ->
  match Doctest.verify_file environment ~markdown_path with
  | Ok () -> ()
  | Error error -> Alcotest.fail (Doctest.format_error ~markdown_path error)

(** The markdown files whose inline queries must be valid RA: the top-level
    docs, everything under [docs/], and each library's README. Each directory is
    copied into the build tree by a [(deps)] glob in [test/integration/dune].
    [dev/README.md] is left out, since its inline code is shell, and so is
    [docs/rough-edges.md], whose examples are broken on purpose. *)
let inline_query_files () =
  let markdown_files_in directory =
    Sys.readdir directory |> Array.to_list
    |> List.filter (fun file_name -> Filename.check_suffix file_name ".md")
    |> List.map (Filename.concat directory)
  in
  let library_readmes =
    Sys.readdir "../../lib" |> Array.to_list
    |> List.map (fun library -> Filename.concat "../../lib" library)
    |> List.map (fun directory -> Filename.concat directory "README.md")
    |> List.filter Sys.file_exists
  in
  List.concat_map markdown_files_in
    [ "../.."; "../../docs"; "../../docs/claude" ]
  @ library_readmes
  |> List.filter (fun path -> path <> "../../docs/rough-edges.md")
  |> List.sort String.compare

(** Check every inline query in [markdown_path] parses and lowers, failing with
    each one that doesn't, by line. *)
let check_inline_queries markdown_path () =
  let failures =
    Doctest.read_file markdown_path
    |> Doctest.extract_inline_queries
    |> List.filter_map (fun (inline_query : Doctest.inline_query) ->
        match Doctest.check_inline_query inline_query with
        | Ok () -> None
        | Error message ->
            Some
              (Printf.sprintf "%s:%d: `%s`: %s" markdown_path
                 inline_query.starts_at_line inline_query.source message))
  in
  if failures <> [] then Alcotest.fail (String.concat "\n" failures)

let () =
  let inline_query_cases =
    List.map
      (fun markdown_path ->
        Alcotest.test_case
          (Printf.sprintf "%s has only valid inline queries" markdown_path)
          `Quick
          (check_inline_queries markdown_path))
      (inline_query_files ())
  in
  let cases =
    List.map
      (fun markdown_path ->
        Alcotest.test_case
          (Printf.sprintf
             "%s verifies clean against the demo-seeded environment"
             markdown_path)
          `Slow (verify_one markdown_path))
      verified_files
  in
  Alcotest.run "documentation"
    [ ("doctest", cases); ("inline queries", inline_query_cases) ]
