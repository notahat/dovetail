module Plan = Dovetail_plan
module Expression = Dovetail_core.Expression
module Row = Dovetail_core.Row
module Scalar = Dovetail_core.Scalar

(* Walk [expression] once, producing the value-producing closure paired
   with the value's static kind. The closure shape is the whole point:
   name lookups and operator dispatch happen here, and the closure
   captures only the resolved positions and primitive operators it
   needs, so the per-row caller does no name lookup and pays only array
   indices plus structural compares. Short-circuit evaluation for
   [And] / [Or] is built into the produced closure: the right operand
   is only read when the left's verdict doesn't determine the result.

   Pre: [expression] has been validated by [Plan.Typecheck] -- every
   [Column] reference resolves uniquely, every [Compare]'s operands
   agree on kind and (for ordering operators) the kind is ordered, and
   every [And] / [Or] / [Not] operand has kind [Bool]. The [assert
   false] arms below mark places where Typecheck's guarantees keep
   bad cases from reaching the closure. *)
let rec resolve_value row_kind :
    Plan.Physical.t Expression.t -> Scalar.kind * (Row.value -> Scalar.value) =
 fun expression ->
  match expression with
  | Literal value ->
      let kind = Scalar.kind_of value in
      let read (_row : Row.value) = value in
      (kind, read)
  | Column reference -> (
      match Row.find_field row_kind reference with
      | Ok (column_position, field) ->
          let read (row : Row.value) = row.(column_position) in
          (field.kind, read)
      (* Typecheck has resolved every column reference; the Error arm is
         unreachable. *)
      | Error _ -> assert false)
  | Compare { left; op; right } ->
      let _left_kind, read_left = resolve_value row_kind left in
      let _right_kind, read_right = resolve_value row_kind right in
      let comparator =
        match op with
        | Equal -> ( = )
        | NotEqual -> ( <> )
        | Less -> ( < )
        | LessEqual -> ( <= )
        | Greater -> ( > )
        | GreaterEqual -> ( >= )
      in
      let read row =
        Scalar.Bool (comparator (read_left row) (read_right row))
      in
      (Scalar.Bool, read)
  | And (left, right) ->
      let _left_kind, read_left = resolve_value row_kind left in
      let _right_kind, read_right = resolve_value row_kind right in
      let read row =
        (* Short-circuit: the right operand is only read when the left is
           true. Typecheck guarantees Bool operands; non-Bool arms are
           unreachable. *)
        match read_left row with
        | Scalar.Bool false -> Scalar.Bool false
        | Scalar.Bool true -> read_right row
        | _ -> assert false
      in
      (Scalar.Bool, read)
  | Or (left, right) ->
      let _left_kind, read_left = resolve_value row_kind left in
      let _right_kind, read_right = resolve_value row_kind right in
      let read row =
        (* Short-circuit: the right operand is only read when the left is
           false. Typecheck guarantees Bool operands; non-Bool arms are
           unreachable. *)
        match read_left row with
        | Scalar.Bool true -> Scalar.Bool true
        | Scalar.Bool false -> read_right row
        | _ -> assert false
      in
      (Scalar.Bool, read)
  | Not operand ->
      let _operand_kind, read_operand = resolve_value row_kind operand in
      let read row =
        (* Typecheck guarantees a Bool operand; the non-Bool arm is
           unreachable. *)
        match read_operand row with
        | Scalar.Bool true -> Scalar.Bool false
        | Scalar.Bool false -> Scalar.Bool true
        | _ -> assert false
      in
      (Scalar.Bool, read)

let resolve row_kind expression =
  let _kind, read_value = resolve_value row_kind expression in
  fun (row : Row.value) ->
    (* Typecheck guarantees the top expression has kind Bool; the
       non-Bool arm is unreachable. *)
    match read_value row with
    | Scalar.Bool flag -> flag
    | _ -> assert false
