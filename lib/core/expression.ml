type comparison_operator =
  | Equal
  | Not_equal
  | Less
  | Less_equal
  | Greater
  | Greater_equal

type 'plan t =
  | Literal of Scalar.value
  | Attribute_reference of Row.attribute_reference
  | Compare of {
      left : 'plan t;
      operator : comparison_operator;
      right : 'plan t;
    }
  | And of 'plan t * 'plan t
  | Or of 'plan t * 'plan t
  | Not of 'plan t
  | Exists of 'plan
  | In of { value : 'plan t; subquery : 'plan }
  | Only of 'plan
  | Default of { value : 'plan t; default : 'plan t }

let rec map_subqueries map_plan expression =
  let map = map_subqueries map_plan in
  match expression with
  | Literal value -> Literal value
  | Attribute_reference reference -> Attribute_reference reference
  | Compare { left; operator; right } ->
      Compare { left = map left; operator; right = map right }
  | And (left, right) -> And (map left, map right)
  | Or (left, right) -> Or (map left, map right)
  | Not operand -> Not (map operand)
  | Exists plan -> Exists (map_plan plan)
  | In { value; subquery } ->
      In { value = map value; subquery = map_plan subquery }
  | Only plan -> Only (map_plan plan)
  | Default { value; default } ->
      Default { value = map value; default = map default }

let rec subqueries = function
  | Literal _ | Attribute_reference _ -> []
  | Compare { left; right; _ }
  | And (left, right)
  | Or (left, right)
  | Default { value = left; default = right } ->
      subqueries left @ subqueries right
  | Not operand -> subqueries operand
  | Exists plan | Only plan -> [ plan ]
  | In { value; subquery } -> subqueries value @ [ subquery ]

let rec attribute_references = function
  | Attribute_reference reference -> [ reference ]
  | Compare { left; right; _ }
  | And (left, right)
  | Or (left, right)
  | Default { value = left; default = right } ->
      attribute_references left @ attribute_references right
  | Not operand | In { value = operand; _ } -> attribute_references operand
  | Literal _ | Exists _ | Only _ -> []

let rec map_attribute_references map_reference expression =
  let map = map_attribute_references map_reference in
  match expression with
  | Attribute_reference reference ->
      Attribute_reference (map_reference reference)
  | Compare { left; operator; right } ->
      Compare { left = map left; operator; right = map right }
  | And (left, right) -> And (map left, map right)
  | Or (left, right) -> Or (map left, map right)
  | Not operand -> Not (map operand)
  | In { value; subquery } -> In { value = map value; subquery }
  | Default { value; default } ->
      Default { value = map value; default = map default }
  | Literal _ | Exists _ | Only _ -> expression

let rec flatten_conjunction = function
  | And (left, right) -> flatten_conjunction left @ flatten_conjunction right
  | conjunct -> [ conjunct ]

let build_conjunction = function
  | [] -> None
  | first :: rest ->
      Some (List.fold_left (fun left right -> And (left, right)) first rest)

let find_first_conjunct try_match conjuncts =
  let rec walk before = function
    | [] -> None
    | conjunct :: after -> (
        match try_match conjunct with
        | Some matched -> Some (matched, List.rev_append before after)
        | None -> walk (conjunct :: before) after)
  in
  walk [] conjuncts

let render_operator = function
  | Equal -> "="
  | Not_equal -> "<>"
  | Less -> "<"
  | Less_equal -> "<="
  | Greater -> ">"
  | Greater_equal -> ">="

(* Pretty-printer precedence levels, higher value binds tighter. The
   formatter wraps a sub-expression in parens when its precedence is
   below the surrounding context's minimum, so a reader can see how the
   expression groups. *)
let precedence_or = 1
let precedence_and = 2
let precedence_not = 3
let precedence_compare = 4
let precedence_default = 5
let precedence_atom = 6

let precedence_of = function
  | Literal _ | Attribute_reference _ | Exists _ | Only _ -> precedence_atom
  | Default _ -> precedence_default
  | Compare _ | In _ -> precedence_compare
  | Not _ -> precedence_not
  | And _ -> precedence_and
  | Or _ -> precedence_or

(* Render [expression] inside a context that requires at least
   [min_precedence]. Below the minimum, wrap in parens and recurse with
   a fresh context. Above or equal, render the node directly.

   For each left-associative binary operator the right operand is
   rendered at one precedence level higher than the left, so a same-
   precedence node on the right is parenthesised to preserve meaning
   when re-parsed. [??] associates to the right, so there it's the left
   operand that's rendered one level higher. *)
let rec format_at min_precedence formatter expression =
  let precedence = precedence_of expression in
  if precedence < min_precedence then
    Format.fprintf formatter "(%a)" (format_at 0) expression
  else
    match expression with
    | Literal value -> Scalar.format formatter value
    | Attribute_reference reference ->
        Format.pp_print_string formatter
          (Row.attribute_reference_to_string reference)
    | Compare { left; operator; right } ->
        Format.fprintf formatter "%a %s %a"
          (format_at (precedence_compare + 1))
          left (render_operator operator)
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
    | Exists _ -> Format.pp_print_string formatter "exists(...)"
    | Only _ -> Format.pp_print_string formatter "only(...)"
    | In { value; _ } ->
        Format.fprintf formatter "%a in (...)"
          (format_at (precedence_compare + 1))
          value
    | Default { value; default } ->
        Format.fprintf formatter "%a ?? %a"
          (format_at (precedence_default + 1))
          value
          (format_at precedence_default)
          default

let format formatter expression = format_at 0 formatter expression
