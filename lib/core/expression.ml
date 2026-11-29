type comparison_op =
  | Equal
  | NotEqual
  | Less
  | LessEqual
  | Greater
  | GreaterEqual

type t =
  | Literal of Scalar.value
  | Column of Row.column_reference
  | Compare of { left : t; op : comparison_op; right : t }
  | And of t * t
  | Or of t * t
  | Not of t

let render_op = function
  | Equal -> "="
  | NotEqual -> "<>"
  | Less -> "<"
  | LessEqual -> "<="
  | Greater -> ">"
  | GreaterEqual -> ">="

(* Pretty-printer precedence levels, higher value binds tighter. The
   formatter wraps a sub-expression in parens when its precedence is
   below the surrounding context's minimum -- that keeps the rendering
   unambiguous when re-parsed. *)
let precedence_or = 1
let precedence_and = 2
let precedence_not = 3
let precedence_compare = 4
let precedence_atom = 5

let precedence_of = function
  | Literal _ | Column _ -> precedence_atom
  | Compare _ -> precedence_compare
  | Not _ -> precedence_not
  | And _ -> precedence_and
  | Or _ -> precedence_or

(* Render [expression] inside a context that requires at least
   [min_precedence]. Below the minimum, wrap in parens and recurse with
   a fresh context. Above or equal, render the node directly.

   For each left-associative binary operator the right operand is
   rendered at one precedence level higher than the left, so a same-
   precedence node on the right is parenthesised to preserve meaning
   when re-parsed. *)
let rec format_at min_precedence formatter expression =
  let precedence = precedence_of expression in
  if precedence < min_precedence then
    Format.fprintf formatter "(%a)" (format_at 0) expression
  else
    match expression with
    | Literal value -> Scalar.format formatter value
    | Column reference ->
        Format.pp_print_string formatter (Row.format_column_reference reference)
    | Compare { left; op; right } ->
        Format.fprintf formatter "%a %s %a"
          (format_at (precedence_compare + 1))
          left (render_op op)
          (format_at (precedence_compare + 1))
          right
    | And (left, right) ->
        Format.fprintf formatter "%a and %a" (format_at precedence_and) left
          (format_at (precedence_and + 1))
          right
    | Or (left, right) ->
        Format.fprintf formatter "%a or %a" (format_at precedence_or) left
          (format_at (precedence_or + 1))
          right
    | Not operand ->
        Format.fprintf formatter "not %a" (format_at precedence_not) operand

let format formatter expression = format_at 0 formatter expression
