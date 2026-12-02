defmodule Ecto.Adapters.ClickHouse.InsertColumnOrderTest do
  use Ecto.Integration.Case
  alias Ecto.Integration.TestRepo

  @columns Enum.map(1..40, &:"column_#{&1}")
  @sorted_names @columns |> Enum.map(&Atom.to_string/1) |> Enum.sort()

  setup do
    columns = Enum.map_join(@columns, ", ", &"#{&1} UInt64")
    TestRepo.query!("CREATE TABLE wide_rows (#{columns}) ENGINE MergeTree ORDER BY tuple()")
    on_exit(fn -> TestRepo.query!("DROP TABLE IF EXISTS wide_rows") end)

    handler_id = make_ref()

    :telemetry.attach(
      handler_id,
      [:ch, :query, :start],
      &__MODULE__.send_statement/4,
      self()
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  def send_statement(_event, _measurements, %{query: query}, test) do
    send(test, {:statement, query.statement})
  end

  test "insert_all names columns in sorted order for maps and keyword lists" do
    rows = [Map.new(@columns, &{&1, 1}), Map.new(@columns, &{&1, 2})]
    types = Enum.map(@columns, &{&1, :u64})

    assert {2, nil} = TestRepo.insert_all("wide_rows", rows, types: types)
    assert column_names(receive_insert()) == @sorted_names

    assert {2, nil} =
             TestRepo.insert_all("wide_rows", Enum.map(rows, &Map.to_list/1), types: types)

    assert column_names(receive_insert()) == @sorted_names

    assert TestRepo.query!("SELECT sum(column_1), sum(column_40) FROM wide_rows").rows == [[6, 6]]
  end

  defp receive_insert do
    assert_receive {:statement, statement}
    statement = IO.iodata_to_binary(statement)
    if String.starts_with?(statement, "INSERT"), do: statement, else: receive_insert()
  end

  defp column_names(statement) do
    [_, names] = Regex.run(~r/\(([^)]*)\)/, statement)
    names |> String.split(",") |> Enum.map(&(&1 |> String.trim() |> String.trim("\"")))
  end
end
