defmodule Quantity.TraceTest do
  use Quantity.Test.Case

  alias Quantity.Trace

  doctest Quantity.Trace

  defp usage, do: Quantity.annotate(~Q[10.000 kWh], %{device_id: 7})

  defp invoice_line do
    usage()
    |> Quantity.mult(~d[0.5], meta: %{name: "reduction factor"})
    |> Quantity.mult(~Q[2.5 DKK/kWh], meta: %{name: "conversion factor"})
    |> Quantity.round(3)
  end

  describe "untraced quantities" do
    test "operations without meta on untraced operands stay untraced" do
      result = ~Q[10 kWh] |> Quantity.mult(~d[0.5]) |> Quantity.round(1)

      assert result.trace == nil
      assert result == ~Q[5.0 kWh]
    end

    test "sum of untraced quantities stays untraced" do
      assert Quantity.sum([~Q[1 kWh], ~Q[2 kWh]]) == {:ok, ~Q[3 kWh]}
    end
  end

  describe "annotate/2" do
    test "turns an untraced quantity into an annotated input leaf" do
      q = Quantity.annotate(~Q[10 kWh], %{device_id: 7})

      assert %Trace{op: :input, operands: [], meta: %{device_id: 7}, value: value, unit: "kWh"} = q.trace
      assert value == ~d[10]
    end

    test "accepts a keyword list" do
      assert Quantity.annotate(~Q[10 kWh], device_id: 7).trace.meta == %{device_id: 7}
    end

    test "merges into the top node of a traced quantity, later call wins" do
      q =
        usage()
        |> Quantity.mult(2)
        |> Quantity.annotate(%{label: "a", x: 1})
        |> Quantity.annotate(%{label: "b"})

      assert q.trace.op == :mult
      assert q.trace.meta == %{label: "b", x: 1}
      assert [%Trace{op: :input, meta: %{device_id: 7}}, _] = q.trace.operands
    end
  end

  describe "contagion" do
    test "a traced operand makes the result traced, untraced operands become anonymous leaves" do
      result = Quantity.add!(usage(), ~Q[5.000 kWh])

      assert %Trace{op: :add, meta: %{}, operands: [left, right]} = result.trace
      assert left.meta == %{device_id: 7}
      assert %Trace{op: :input, meta: %{}, unit: "kWh"} = right
      assert right.value == ~d[5.000]
    end

    test "the traced operand may be the second one" do
      assert Quantity.sub!(~Q[20.000 kWh], usage()).trace.op == :sub
    end

    test "meta alone starts tracing" do
      result = Quantity.mult(~Q[10 kWh], 2, meta: %{name: "double"})

      assert %Trace{op: :mult, meta: %{name: "double"}, operands: [a, b]} = result.trace
      assert a.value == ~d[10]
      assert b.value == ~d[2]
      assert b.unit == 1
    end

    test "scalars are recorded as unit-less leaves" do
      result = Quantity.mult(usage(), ~d[0.5])

      assert [_, %Trace{op: :input, unit: 1} = scalar] = result.trace.operands
      assert scalar.value == ~d[0.5]
    end

    test "each node records the result at that step" do
      result = invoice_line()

      assert result == %{result | value: ~d[12.500], unit: "DKK"}
      assert result.trace.value == ~d[12.500]
      assert [%Trace{op: :mult, value: v, unit: "DKK"}] = result.trace.operands
      assert v == ~d[12.50000]
    end
  end

  describe "recorded operations" do
    test "round records decimals as args" do
      assert %Trace{op: :round, args: [decimals: 3]} = invoice_line().trace
    end

    test "div, inverse and abs" do
      assert Quantity.div(usage(), ~Q[2 h]).trace.op == :div
      assert Quantity.div(usage(), 2).trace.op == :div

      inverse = Quantity.inverse(usage())
      assert %Trace{op: :inverse, operands: [_]} = inverse.trace

      assert %Trace{op: :abs, operands: [_]} = Quantity.abs(usage()).trace
    end

    test "every operation accepts meta" do
      meta = [meta: %{step: 1}]

      for result <- [
            Quantity.add!(~Q[1 a], ~Q[1 a], meta),
            Quantity.sub!(~Q[1 a], ~Q[1 a], meta),
            elem(Quantity.add(~Q[1 a], ~Q[1 a], meta), 1),
            elem(Quantity.sub(~Q[1 a], ~Q[1 a], meta), 1),
            Quantity.mult(~Q[1 a], 2, meta),
            Quantity.div(~Q[1 a], 2, meta),
            Quantity.inverse(~Q[1 a], meta),
            Quantity.round(~Q[1 a], 2, meta),
            Quantity.abs(~Q[1 a], meta),
            Quantity.convert_unit(~Q[1000 Wh], "kWh", 3, meta),
            Quantity.sum!([~Q[1 a]], meta),
            Quantity.sum!([~Q[1 a]], 0, "a", meta)
          ] do
        assert result.trace.meta == %{step: 1}
      end
    end

    test "add with mismatched units still errors" do
      assert Quantity.add(usage(), ~Q[1 m]) == :error
      assert Quantity.sub(usage(), ~Q[1 m]) == :error
    end

    test "convert_unit records the target unit and exponent" do
      result = ~Q[1234E3 Wh] |> Quantity.annotate(%{}) |> Quantity.convert_unit("MWh", 6)

      assert %Trace{op: :convert_unit, args: [unit: "MWh", exponent: 6], unit: "MWh"} = result.trace
      assert Quantity.equals?(result, ~Q[1.234 MWh])
    end

    test "sum is a single n-ary node" do
      readings = for n <- 1..3, do: Quantity.annotate(Quantity.new(n, 0, "kWh"), %{reading: n})

      assert {:ok, total} = Quantity.sum(readings)
      assert total.trace.op == :sum
      assert Enum.map(total.trace.operands, & &1.meta) == [%{reading: 1}, %{reading: 2}, %{reading: 3}]
      assert Quantity.equals?(total, ~Q[6 kWh])
    end

    test "sum with mismatched units still errors" do
      assert Quantity.sum([usage(), ~Q[1 m]]) == :error
      assert Quantity.sum([], meta: %{a: 1}) == :error
    end

    test "sum of empty list with fallback and meta records an operand-less node" do
      assert {:ok, zero} = Quantity.sum([], -2, "DKK", meta: %{label: "nothing"})
      assert %Trace{op: :sum, operands: [], meta: %{label: "nothing"}} = zero.trace
    end

    test "reduce passes the trace through" do
      traced = Quantity.mult(usage(), 1)
      assert Quantity.reduce(traced).trace == traced.trace
    end

    test "to_zero returns an untraced quantity" do
      assert Quantity.to_zero(usage()) == ~Q[0.000 kWh]
    end
  end

  describe "equality and output" do
    test "equals?, compare and zero? ignore the trace" do
      assert Quantity.equals?(usage(), ~Q[10 kWh])
      assert Quantity.compare(usage(), ~Q[10.000 kWh]) == :eq
      refute Quantity.zero?(usage())
    end

    test "to_string and JSON drop the trace" do
      assert Quantity.to_string(invoice_line()) == "12.500 DKK"
      assert Jason.encode!(invoice_line()) == ~S|"12.500 DKK"|
    end

    test "inspect marks traced quantities" do
      assert inspect(invoice_line()) == "#Quantity<12.500 DKK, traced>"
      assert inspect(~Q[12.500 DKK]) == "~Q[12.500 DKK]"
    end
  end

  describe "to_map/1" do
    test "exports a versioned JSON-safe tree" do
      map = Trace.to_map(invoice_line())

      assert %{"version" => 1, "trace" => root} = map
      assert root["op"] == "round"
      assert root["value"] == "12.500 DKK"
      assert root["args"] == %{"decimals" => 3}

      [conversion] = root["operands"]
      assert conversion["meta"] == %{name: "conversion factor"}

      [reduction, price] = conversion["operands"]
      assert price == %{"op" => "input", "value" => "2.5 DKK/kWh", "args" => %{}, "meta" => %{}, "operands" => []}

      [value, factor] = reduction["operands"]
      assert value["meta"] == %{device_id: 7}
      assert factor["value"] == "0.5"

      assert {:ok, _} = Jason.encode(map)
    end

    test "an untraced quantity exports as a single input leaf" do
      assert Trace.to_map(~Q[1 kWh])["trace"]["op"] == "input"
    end
  end

  describe "explain/1" do
    test "renders formulas with inline operands and an aligned label column" do
      assert Trace.explain(invoice_line()) == """
             12.500 DKK = round(12.50000 DKK, 3)
             └─ 12.50000 DKK = 5.0000 kWh * 2.5 DKK/kWh  conversion factor
                └─ 5.0000 kWh = 10.000 kWh * 0.5         reduction factor
                   └─ 10.000 kWh                         device_id: 7\
             """
    end

    test "draws siblings with tree lines and expands only operands with operands or meta" do
      start_reading = Quantity.annotate(~Q[120 units], reading: :start, date: ~D[2025-01-01])
      end_reading = Quantity.annotate(~Q[1362 units], reading: :end, date: ~D[2025-12-31])
      other = ~Q[10 units] |> Quantity.annotate(%{}) |> Quantity.mult(2)

      total =
        end_reading
        |> Quantity.sub!(start_reading, meta: %{name: "usage", room: "Stue"})
        |> Quantity.add!(other)

      assert Trace.explain(total) == """
             1262 units = 1242 units + 20 units
             ├─ 1242 units = 1362 units - 120 units  usage · room: Stue
             │  ├─ 1362 units                        date: 2025-12-31 · reading: end
             │  └─ 120 units                         date: 2025-01-01 · reading: start
             └─ 20 units = 10 units * 2\
             """
    end

    test "formulas for the remaining operations" do
      q = Quantity.annotate(~Q[-4 m], %{})

      assert Trace.explain(Quantity.div(q, 2)) == "-2 m = -4 m / 2"
      assert Trace.explain(Quantity.inverse(q)) == "-0.25 1/m = 1 / -4 m"
      assert Trace.explain(Quantity.abs(q)) == "4 m = |-4 m|"

      converted = ~Q[1234E3 Wh] |> Quantity.annotate(%{}) |> Quantity.convert_unit("MWh", 6)
      assert Trace.explain(converted) == "1.234 MWh = 1234E3 Wh / 10^6 Wh/MWh"

      to_mm = ~Q[25.2 m] |> Quantity.annotate(%{}) |> Quantity.convert_unit("mm", -3)
      assert Trace.explain(to_mm) == "252E2 mm = 25.2 m * 10^3 mm/m"

      renamed = ~Q[5 kWh] |> Quantity.annotate(%{}) |> Quantity.convert_unit("kilowatt_hour", 0)
      assert Trace.explain(renamed) == "5 kilowatt_hour = 5 kWh * 1 kilowatt_hour/kWh"

      few = Quantity.sum!([q, ~Q[1 m], ~Q[2 m]])
      assert Trace.explain(few) == "-1 m = -4 m + 1 m + 2 m"

      many = Quantity.sum!([q | List.duplicate(~Q[1 m], 4)])
      assert Trace.explain(many) == "0 m = sum of 5"

      assert Trace.explain(Quantity.sum!([], 0, "m", meta: %{name: "none"})) == "0 m = sum of 0  none"
    end

    test "formats meta values without inspect where possible" do
      q = Quantity.annotate(~Q[1 m], name: :thing, list: [1, 2], map: %{a: 1}, missing: nil, quantity: ~Q[2 m])

      assert Trace.explain(q) == "1 m  thing · list: [1, 2] · map: %{a: 1} · missing: nil · quantity: 2 m"
    end
  end
end
