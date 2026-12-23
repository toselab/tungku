defmodule ExampleElixirMix do
  @moduledoc "example_elixir_mix: one page from a Mix project without packages, on Erlang's own sockets."
  use Application

  def start(_type, _args) do
    port = String.to_integer(System.get_env("PORT", "4000"))
    Supervisor.start_link([{Task, fn -> listen(port) end}], strategy: :one_for_one)
  end

  defp listen(port) do
    options = [:binary, packet: :http_bin, active: false, reuseaddr: true, ip: {127, 0, 0, 1}]
    {:ok, socket} = :gen_tcp.listen(port, options)
    accept(socket)
  end

  defp accept(socket) do
    {:ok, client} = :gen_tcp.accept(socket)
    Task.start(fn -> answer(client) end)
    accept(socket)
  end

  defp answer(client) do
    host = read(client, "unknown")
    [{_name, _number, library} | _] = :crypto.info_lib()

    body =
      "example_elixir_mix: ok\n" <>
        "Elixir #{System.version()} on Erlang/OTP #{System.otp_release()}, #{library}\n" <>
        "host: #{host}\n"

    :gen_tcp.send(client, [
      "HTTP/1.1 200 OK\r\ncontent-type: text/plain; charset=utf-8\r\n",
      "content-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n",
      body
    ])

    :gen_tcp.close(client)
  end

  defp read(client, host) do
    case :gen_tcp.recv(client, 0, 5000) do
      {:ok, {:http_header, _, :Host, _, value}} -> read(client, value)
      {:ok, :http_eoh} -> host
      {:ok, _} -> read(client, host)
      _ -> host
    end
  end
end
