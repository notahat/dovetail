module Plan = Dovetail_plan

let lower (ast : Ast.t) : Plan.Logical.t =
  match ast with Name table_name -> Scan { table = table_name }
