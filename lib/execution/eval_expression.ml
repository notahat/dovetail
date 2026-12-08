open Dovetail_core
module Plan = Dovetail_plan

(* A closure reading the value of the attribute [reference] names. An
   attribute of the row being evaluated, of kind [row_kind], is read from
   each row the closure is given. An attribute of an [enclosing] row has the
   same value for every such row, so it is read once, here. *)
let resolve_attribute ~(enclosing : Row.t list) row_kind reference =
  let scope =
    row_kind
    :: List.map (fun (enclosing_row : Row.t) -> enclosing_row.kind) enclosing
  in
  match Row.find_in_scope scope reference with
  | Ok { depth = 0; position; _ } -> fun (row : Row.value) -> row.(position)
  | Ok { depth; position; _ } ->
      let value = (List.nth enclosing (depth - 1)).value.(position) in
      fun (_row : Row.value) -> value
  (* Typecheck has resolved every attribute reference; the Error arm is
     unreachable. *)
  | Error _ -> assert false

(* [run_in_row], which runs a subquery inside a row, as a closure that runs it
   as often as [runs] says. For [Once], the first row's answer is kept and
   given for every later row, so the subquery runs on the first row that
   needs it, and not at all if none does. The answer lasts as long as the
   closure, which is rebuilt whenever the enclosing rows change, so it never
   outlives them. A failed run keeps nothing, so the error comes from the row
   that needed the answer. *)
let run_as_often_as (runs : Plan.Physical.runs) run_in_row =
  match runs with
  | Once_per_row -> run_in_row
  | Once -> (
      let kept_answer = ref None in
      fun row ->
        match !kept_answer with
        | Some answer -> answer
        | None ->
            let answer = run_in_row row in
            kept_answer := Some answer;
            answer)

(* An [In]'s closure, where [read_value] reads the value sought from a row,
   and [run_in_row row read] runs the subquery inside [row] and hands [read]
   its values. Marked [Once_per_row], the subquery runs afresh for each row
   and stops at the first match. Marked [Once], it runs at most twice,
   through a [Subquery_values] that lasts as long as the closure. *)
let resolve_in ~(runs : Plan.Physical.runs) ~read_value run_in_row =
  match runs with
  | Once_per_row ->
      fun row ->
        let sought = read_value row in
        Scalar.Bool (run_in_row row (Seq.exists (fun value -> value = sought)))
  | Once ->
      let values = Subquery_values.create () in
      fun row ->
        let sought = read_value row in
        Scalar.Bool
          (Subquery_values.contains values ~run:(run_in_row row) sought)

(* Walk [expression] once, producing the closure that reads its value. The
   closure shape is the whole point: name lookups and operator dispatch
   happen here, and the closure captures only the resolved positions and
   primitive operators it needs, so the per-row caller does no name lookup
   and pays only array indices plus structural compares. Short-circuit
   evaluation for [And] / [Or] is built into the produced closure: the right
   operand is only read when the left's verdict doesn't determine the
   result.

   Pre: [expression] has been validated by [Plan.Typecheck] -- every
   [Attribute_reference] reference resolves uniquely, every [Compare]'s operands
   have comparable kinds and (for ordering operators) ordered ones, and
   every [And] / [Or] / [Not] operand has kind [Bool]. The [assert
   false] arms below mark places where Typecheck's guarantees keep
   bad cases from reaching the closure. *)
let rec resolve_value ~(eval_subquery : Sub_plan_evaluator.eval_subquery)
    ~enclosing row_kind : Plan.Physical.expression -> Row.value -> Scalar.value
    =
 fun expression ->
  let resolve_value = resolve_value ~eval_subquery ~enclosing row_kind in
  (* Run the subquery [plan] with [row] as its innermost enclosing row, so
     names in [plan] can refer to [row]. [plan]'s result relation goes to
     [continue]. *)
  let run_inside row plan continue =
    let current : Row.t = { kind = row_kind; value = row } in
    eval_subquery.eval_subquery ~enclosing:(current :: enclosing) plan continue
  in
  match expression with
  | Literal value -> fun (_row : Row.value) -> value
  | Attribute_reference reference ->
      resolve_attribute ~enclosing row_kind reference
  | Compare { left; operator; right } ->
      let read_left = resolve_value left in
      let read_right = resolve_value right in
      let comparator =
        match operator with
        | Equal -> ( = )
        | Not_equal -> ( <> )
        | Less -> ( < )
        | Less_equal -> ( <= )
        | Greater -> ( > )
        | Greater_equal -> ( >= )
      in
      fun row -> Scalar.Bool (comparator (read_left row) (read_right row))
  | And (left, right) -> (
      let read_left = resolve_value left in
      let read_right = resolve_value right in
      fun row ->
        (* Short-circuit: the right operand is only read when the left is
           true. Typecheck guarantees Bool operands; non-Bool arms are
           unreachable. *)
        match read_left row with
        | Scalar.Bool false -> Scalar.Bool false
        | Scalar.Bool true -> read_right row
        | _ -> assert false)
  | Or (left, right) -> (
      let read_left = resolve_value left in
      let read_right = resolve_value right in
      fun row ->
        (* Short-circuit: the right operand is only read when the left is
           false. Typecheck guarantees Bool operands; non-Bool arms are
           unreachable. *)
        match read_left row with
        | Scalar.Bool true -> Scalar.Bool true
        | Scalar.Bool false -> read_right row
        | _ -> assert false)
  | Not operand -> (
      let read_operand = resolve_value operand in
      fun row ->
        (* Typecheck guarantees a Bool operand; the non-Bool arm is
           unreachable. *)
        match read_operand row with
        | Scalar.Bool true -> Scalar.Bool false
        | Scalar.Bool false -> Scalar.Bool true
        | _ -> assert false)
  | Default { value; default } -> (
      let read_value = resolve_value value in
      let read_default = resolve_value default in
      fun row ->
        (* The default is only read when it's needed. *)
        match read_value row with
        | Scalar.None -> read_default row
        | present -> present)
  | Exists { plan; runs } ->
      (* The subquery runs inside the row, as often as [runs] says. Its value
         sequence is lazy, so the check stops at the first row it yields. *)
      run_as_often_as runs (fun row ->
          run_inside row plan (fun relation ->
              Scalar.Bool (not (Seq.is_empty relation.value))))
  | In { value; subquery = { plan; runs } } ->
      (* The subquery runs inside the row, and hands over its single
         attribute's values, which Typecheck guarantees it has. *)
      let read_value = resolve_value value in
      let run_in_row row read =
        run_inside row plan (fun relation ->
            read
              (Seq.map
                 (fun (subquery_row : Row.value) -> subquery_row.(0))
                 relation.value))
      in
      resolve_in ~runs ~read_value run_in_row
  | Only { plan; runs } ->
      (* As for [Exists], the subquery runs inside the row, as often as [runs]
         says. Every row is counted, so the error can say how many there
         were. Typecheck guarantees a single attribute. *)
      run_as_often_as runs (fun row ->
          run_inside row plan (fun relation ->
              match List.of_seq relation.value with
              | [ only_row ] -> only_row.(0)
              | rows ->
                  failwith
                    (Printf.sprintf "only: expected one row, got %d"
                       (List.length rows))))

let build_predicate ~eval_subquery ~enclosing row_kind expression =
  let read_value =
    resolve_value ~eval_subquery ~enclosing row_kind expression
  in
  fun (row : Row.value) ->
    (* Typecheck guarantees the top expression has kind Bool; the
       non-Bool arm is unreachable. *)
    match read_value row with
    | Scalar.Bool flag -> flag
    | _ -> assert false

let evaluate ~eval_subquery expression =
  resolve_value ~eval_subquery ~enclosing:[] [] expression [||]
