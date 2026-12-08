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

let () =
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
  Alcotest.run "documentation" [ ("doctest", cases) ]
