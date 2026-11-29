module Plan = Dovetail_plan
open Dovetail_core

(* The kind of the column [reference] names, with a closure reading its
   value. A column of the row being evaluated, of kind [row_kind], is read
   from each row the closure is given. A column of an [enclosing] row has the
   same value for every such row, so it is read once, here. *)
let resolve_column ~(enclosing : Row.t list) row_kind reference =
  let scope =
    row_kind
    :: List.map (fun (enclosing_row : Row.t) -> enclosing_row.kind) enclosing
  in
  match Row.find_in_scope scope reference with
  | Ok { depth = 0; position; field } ->
      let read (row : Row.value) = row.(position) in
      (field.kind, read)
  | Ok { depth; position; field } ->
      let value = (List.nth enclosing (depth - 1)).value.(position) in
      let read (_row : Row.value) = value in
      (field.kind, read)
  (* Typecheck has resolved every column reference; the Error arm is
     unreachable. *)
  | Error _ -> assert false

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
let rec resolve_value ~(eval_subquery : Eval_recurse.eval_subquery) ~enclosing
    row_kind :
    Plan.Physical.t Expression.t -> Scalar.kind * (Row.value -> Scalar.value) =
 fun expression ->
  let resolve_value = resolve_value ~eval_subquery ~enclosing row_kind in
  match expression with
  | Literal value ->
      let kind = Scalar.kind_of value in
      let read (_row : Row.value) = value in
      (kind, read)
  | Column reference -> resolve_column ~enclosing row_kind reference
  | Compare { left; operator; right } ->
      let _left_kind, read_left = resolve_value left in
      let _right_kind, read_right = resolve_value right in
      let comparator =
        match operator with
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
      let _left_kind, read_left = resolve_value left in
      let _right_kind, read_right = resolve_value right in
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
      let _left_kind, read_left = resolve_value left in
      let _right_kind, read_right = resolve_value right in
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
      let _operand_kind, read_operand = resolve_value operand in
      let read row =
        (* Typecheck guarantees a Bool operand; the non-Bool arm is
           unreachable. *)
        match read_operand row with
        | Scalar.Bool true -> Scalar.Bool false
        | Scalar.Bool false -> Scalar.Bool true
        | _ -> assert false
      in
      (Scalar.Bool, read)
  | Exists subquery ->
      (* The subquery runs afresh for each row, inside that row. Its value
         sequence is lazy, so the check stops at the first row it yields. *)
      let read row =
        let current : Row.t = { kind = row_kind; value = row } in
        eval_subquery.eval_subquery ~enclosing:(current :: enclosing) subquery
          (fun relation -> Scalar.Bool (not (Seq.is_empty relation.value)))
      in
      (Scalar.Bool, read)
  | In { value; subquery } ->
      (* As for [Exists], the subquery runs afresh for each row and stops at
         the first match. Typecheck guarantees it has a single attribute. *)
      let _value_kind, read_value = resolve_value value in
      let read row =
        let sought = read_value row in
        let current : Row.t = { kind = row_kind; value = row } in
        eval_subquery.eval_subquery ~enclosing:(current :: enclosing) subquery
          (fun relation ->
            Scalar.Bool
              (Seq.exists
                 (fun (subquery_row : Row.value) -> subquery_row.(0) = sought)
                 relation.value))
      in
      (Scalar.Bool, read)

let resolve ~eval_subquery ~enclosing row_kind expression =
  let _kind, read_value =
    resolve_value ~eval_subquery ~enclosing row_kind expression
  in
  fun (row : Row.value) ->
    (* Typecheck guarantees the top expression has kind Bool; the
       non-Bool arm is unreachable. *)
    match read_value row with
    | Scalar.Bool flag -> flag
    | _ -> assert false
