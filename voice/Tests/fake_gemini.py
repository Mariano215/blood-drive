"""A stand-in for Gemini Live, to test without a key or a cost.
uv run --with websockets Tests/fake_gemini.py 8799
It answers after speech, asks for one button press, stops talking when interrupted,
and says at the end what it received."""
import array, asyncio, base64, json, math, sys, time
from websockets.asyncio.server import serve

FRAME = 2400  # 100 ms at 24 kHz
TONE = base64.b64encode(array.array("h", (int(9000 * math.sin(i / 9)) for i in range(FRAME))).tobytes()).decode()
QUIET = base64.b64encode(bytes(FRAME * 2)).decode()


async def live(ws):
    first = json.loads(await ws.recv())
    print("connect:", first, "key header:", bool(ws.request.headers.get("x-goog-api-key")))
    send = lambda **e: ws.send(json.dumps(e))
    await send(event_type="interaction.connected")
    chunks, loud, turns, heard, talk_until, results, start = 0, 0, 0, False, 0.0, [], time.time()

    async def speak():
        while True:
            await send(event_type="output.audio.append", data=TONE if time.time() < talk_until else QUIET)
            await asyncio.sleep(0.1)

    task = asyncio.create_task(speak())
    try:
        async for text in ws:
            e = json.loads(text)
            if e["event_type"] == "input.audio.append":
                chunks += 1
                pcm = array.array("h", base64.b64decode(e["data"]))
                assert len(pcm) == 1600
                if max(map(abs, pcm)) > 700:
                    loud, heard, talk_until = chunks, True, 0
                elif heard and chunks - loud >= 4:
                    heard, talk_until = False, time.time() + 5
                    turns += 1
                    words = "press five in calculator" if turns % 2 else "how do tides work"
                    await send(event_type="output.transcript.start", transcript_id=f"t{turns}", source="user")
                    await send(event_type="output.transcript.delta", transcript_id=f"t{turns}", transcription_type="final", text=words)
                    await send(event_type="output.transcript.stop", transcript_id=f"t{turns}")
                    await send(event_type="function_call", call_id=f"c{chunks}", name="press_buttons", arguments={"names": ["5"]})
                    await send(event_type="interaction.status_update", status="in_progress",
                               usage={"total_audio_seconds": time.time() - start})
            else:
                results.append(e)
    finally:
        task.cancel()
        print("chunks:", chunks, "other messages:", results, flush=True)


async def main(port):
    async def create(reader, writer):
        """Answers the create call, and passes the WebSocket on, because the library only reads GET."""
        head = (await reader.readuntil(b"\r\n\r\n")).decode("latin1")
        if head.startswith("POST"):
            size = int([l for l in head.splitlines() if l.lower().startswith("content-length")][0].split(":")[1])
            print("create:", (await reader.readexactly(size)).decode(), flush=True)
            body = b'{"id":"test-session"}'
            writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: %d\r\n\r\n" % len(body) + body)
            await writer.drain()
            writer.close()
            return
        up_reader, up_writer = await asyncio.open_connection("127.0.0.1", port + 1)
        up_writer.write(head.encode("latin1"))

        async def pipe(a, b):
            try:
                while data := await a.read(65536):
                    b.write(data)
                    await b.drain()
            except OSError:
                pass
            finally:
                b.close()

        await asyncio.gather(pipe(reader, up_writer), pipe(up_reader, writer))

    async with serve(live, "127.0.0.1", port + 1), await asyncio.start_server(create, "127.0.0.1", port):
        await asyncio.Future()


asyncio.run(main(int(sys.argv[1])))
