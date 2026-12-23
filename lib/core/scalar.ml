type kind = Int64 | String | Bool | Uuid | Optional of kind

type value =
  | Int64 of int64
  | String of string
  | Bool of bool
  | Uuid of Uuidm.t
  | None

let kind_of : value -> kind = function
  | Int64 _ -> Int64
  | String _ -> String
  | Bool _ -> Bool
  | Uuid _ -> Uuid
  | None -> invalid_arg "Scalar.kind_of: none has no kind of its own"

let accepts ~expected actual = actual = expected || expected = Optional actual

let comparable left right =
  accepts ~expected:left right || accepts ~expected:right left

let fits ~expected value =
  match (expected, value) with
  | Optional _, None -> true
  | _, None -> false
  | _, (Int64 _ | String _ | Bool _ | Uuid _) ->
      accepts ~expected (kind_of value)

let rec kind_to_string : kind -> string = function
  | Int64 -> "int64"
  | String -> "string"
  | Bool -> "bool"
  | Uuid -> "uuid"
  | Optional kind -> kind_to_string kind ^ "?"

(* [text] in double quotes, with a backslash before each double quote or
   backslash inside it. *)
let quote_string text =
  let buffer = Buffer.create (String.length text + 2) in
  Buffer.add_char buffer '"';
  String.iter
    (fun character ->
      if character = '"' || character = '\\' then Buffer.add_char buffer '\\';
      Buffer.add_char buffer character)
    text;
  Buffer.add_char buffer '"';
  Buffer.contents buffer

let format formatter = function
  | Int64 number -> Format.pp_print_string formatter (Int64.to_string number)
  | String text -> Format.pp_print_string formatter (quote_string text)
  | Bool true -> Format.pp_print_string formatter "true"
  | Bool false -> Format.pp_print_string formatter "false"
  | Uuid uuid -> Uuidm.pp formatter uuid
  | None -> Format.pp_print_string formatter "none"

let to_string value = Format.asprintf "%a" format value
