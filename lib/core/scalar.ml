type kind = Int64 | String | Bool | Optional of kind
type value = Int64 of int64 | String of string | Bool of bool | None

let kind_of : value -> kind = function
  | Int64 _ -> Int64
  | String _ -> String
  | Bool _ -> Bool
  | None -> invalid_arg "Scalar.kind_of: none has no kind of its own"

let accepts ~expected actual = actual = expected || expected = Optional actual

let comparable left right =
  accepts ~expected:left right || accepts ~expected:right left

let fits ~expected value =
  match (expected, value) with
  | Optional _, None -> true
  | _, None -> false
  | _, (Int64 _ | String _ | Bool _) -> accepts ~expected (kind_of value)

let rec kind_to_string : kind -> string = function
  | Int64 -> "int64"
  | String -> "string"
  | Bool -> "bool"
  | Optional kind -> kind_to_string kind ^ "?"

let format formatter = function
  | Int64 number -> Format.pp_print_string formatter (Int64.to_string number)
  | String text -> Format.fprintf formatter "\"%s\"" text
  | Bool true -> Format.pp_print_string formatter "true"
  | Bool false -> Format.pp_print_string formatter "false"
  | None -> Format.pp_print_string formatter "none"

let to_string value = Format.asprintf "%a" format value
