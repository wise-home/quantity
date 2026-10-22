defmodule Quantity.Trace do
  @moduledoc """
  Records how a Quantity was calculated, as a tree of operations with optional metadata.

  Tracing is opt-in. A quantity becomes traced when it is annotated with `Quantity.annotate/2` or when an operation is
  given a `meta:` option. Any operation with a traced operand returns a traced result; untraced quantities and scalars
  used along the way are recorded as `:input` leaves without metadata.

  Each node holds the result (`value` and `unit`) at that step, so intermediate values are available without
  recomputing. `meta` on an `:input` node describes the input; on any other node it describes the operation.

  iex> ~Q[10.000 kWh]
  ...> |> Quantity.annotate(%{device_id: 7})
  ...> |> Quantity.mult(~d[0.5], meta: %{name: "reduction factor"})
  ...> |> Quantity.round(2)
  ...> |> Quantity.Trace.explain()
  ~S'''
  5.00 kWh = round (decimals: 2)
    5.0000 kWh = mult %{name: "reduction factor"}
      10.000 kWh %{device_id: 7}
      0.5
  '''
  |> String.trim_trailing()
  """

  @type op :: :input | :add | :sub | :sum | :mult | :div | :inverse | :round | :abs | :convert_unit

  @type t :: %__MODULE__{
          op: op,
          operands: [t],
          args: keyword,
          meta: map,
          value: Decimal.t(),
          unit: Quantity.unit()
        }

  @type meta :: map | keyword

  @export_version 1

  defstruct op: :input,
            operands: [],
            args: [],
            meta: %{},
            value: nil,
            unit: nil

  @doc false
  @spec annotate(Quantity.t(), meta) :: Quantity.t()
  def annotate(%Quantity{trace: nil} = quantity, meta) do
    %{quantity | trace: %{to_node(quantity) | meta: Map.new(meta)}}
  end

  def annotate(%Quantity{trace: trace} = quantity, meta) do
    %{quantity | trace: %{trace | meta: Map.merge(trace.meta, Map.new(meta))}}
  end

  @doc false
  @spec record(Quantity.t(), op, [Quantity.t()], keyword, keyword) :: Quantity.t()
  def record(%Quantity{} = result, op, operands, opts, args \\ []) do
    meta = Keyword.get(opts, :meta)

    if meta != nil or Enum.any?(operands, &traced?/1) do
      trace = %__MODULE__{
        op: op,
        operands: Enum.map(operands, &to_node/1),
        args: args,
        meta: Map.new(meta || %{}),
        value: result.value,
        unit: result.unit
      }

      %{result | trace: trace}
    else
      result
    end
  end

  @doc """
  Exports the trace of a quantity as nested, JSON-encodable maps for storage.

  Operation names and values become strings. `meta` is passed through as is, so whether it can be encoded is up to the
  caller. An untraced quantity exports as a single `"input"` leaf.

  iex> ~Q[2 kWh] |> Quantity.annotate(%{device_id: 7}) |> Quantity.Trace.to_map()
  %{
    "version" => 1,
    "trace" => %{"op" => "input", "value" => "2 kWh", "args" => %{}, "meta" => %{device_id: 7}, "operands" => []}
  }
  """
  @spec to_map(Quantity.t() | t) :: map
  def to_map(%Quantity{} = quantity), do: quantity |> to_node() |> to_map()
  def to_map(%__MODULE__{} = trace), do: %{"version" => @export_version, "trace" => node_to_map(trace)}

  defp node_to_map(trace) do
    %{
      "op" => Atom.to_string(trace.op),
      "value" => value_string(trace),
      "args" => Map.new(trace.args, fn {key, value} -> {Atom.to_string(key), value} end),
      "meta" => trace.meta,
      "operands" => Enum.map(trace.operands, &node_to_map/1)
    }
  end

  @doc """
  Renders the trace as an indented, human-readable tree with the result first and its operands below.
  """
  @spec explain(Quantity.t() | t) :: String.t()
  def explain(%Quantity{} = quantity), do: quantity |> to_node() |> explain()
  def explain(%__MODULE__{} = trace), do: trace |> explain_lines(0) |> Enum.join("\n")

  defp explain_lines(trace, depth) do
    line = String.duplicate("  ", depth) <> value_string(trace) <> op_string(trace) <> meta_string(trace.meta)
    [line | Enum.flat_map(trace.operands, &explain_lines(&1, depth + 1))]
  end

  defp op_string(%{op: :input}), do: ""
  defp op_string(%{op: op, args: []}), do: " = #{op}"

  defp op_string(%{op: op, args: args}) do
    args_string = Enum.map_join(args, ", ", fn {key, value} -> "#{key}: #{inspect(value)}" end)
    " = #{op} (#{args_string})"
  end

  defp meta_string(meta) when map_size(meta) == 0, do: ""
  defp meta_string(meta), do: " " <> inspect(meta)

  defp value_string(trace), do: Quantity.to_string(%Quantity{value: trace.value, unit: trace.unit})

  defp traced?(%Quantity{trace: %__MODULE__{}}), do: true
  defp traced?(_), do: false

  defp to_node(%Quantity{trace: nil} = quantity), do: %__MODULE__{value: quantity.value, unit: quantity.unit}
  defp to_node(%Quantity{trace: trace}), do: trace
end
