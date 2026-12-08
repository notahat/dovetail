open Angstrom

type error = { message : string; offset : int }

(* The result of a parser that has been given all of its input. *)
let finish : _ Unbuffered.state -> _ = function
  | Done (_, value) -> Ok value
  | Fail (offset, _, message) -> Error { message; offset }
  | Partial _ ->
      (* Given input marked [Complete], angstrom never asks for more. *)
      assert false

(* Matching angstrom's final state, rather than using [parse_string], keeps
   the bare failure message and its offset. *)
let run parser query =
  match Unbuffered.parse parser with
  | Partial { continue; _ } ->
      let length = String.length query in
      let buffer = Bigstringaf.of_string query ~off:0 ~len:length in
      finish (continue buffer ~off:0 ~len:length Complete)
  | (Done _ | Fail _) as state -> finish state
