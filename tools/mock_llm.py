"""本地假模型服务：用于验证流式渲染（OpenAI 兼容 + Anthropic Messages）。"""
import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

REPLY = (
    "你好，我是本地测试用的假模型。\n\n"
    "这条回答是逐段推送的，用来验证：\n"
    "1. 流式正文是否按增量渲染；\n"
    "2. 思考过程是否折叠显示；\n"
    "3. 气泡尾巴与时间是否正常。"
)
REASONING = "先确认用户想要的是界面验证，不涉及真实模型调用。于是构造一段固定文本，分片发送。"


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass

    def _system_note(self, body):
        """把收到的 system 提示回显一小段，方便确认人设有没有注入成功。"""
        for m in body.get("messages") or []:
            if isinstance(m, dict) and m.get("role") == "system":
                text = str(m.get("content", ""))
                head = text.strip().replace("\n", " ")[:24]
                return f"（已收到人设：{head}…）\n\n"
        return "（本次请求没有人设）\n\n"

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length) if length else b"{}"
        try:
            body = json.loads(raw or b"{}")
        except Exception:
            body = {}
        self.note = self._system_note(body)

        if self.path.endswith("/messages"):
            self._anthropic(body)
        else:
            self._openai(body)

    def _sse(self, payload):
        chunk = f"data: {json.dumps(payload, ensure_ascii=False)}\n\n".encode()
        self.wfile.write(chunk)
        self.wfile.flush()

    def _openai(self, body):
        stream = body.get("stream", False)
        if not stream:
            data = {
                "choices": [
                    {"message": {"role": "assistant", "content": "pong"}}
                ]
            }
            self._json(data)
            return

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "keep-alive")
        self.end_headers()

        for i in range(0, len(REASONING), 12):
            self._sse({"choices": [{"delta": {"reasoning_content": REASONING[i:i + 12]}}]})
            time.sleep(0.03)
        text = self.note + REPLY
        for i in range(0, len(text), 8):
            self._sse({"choices": [{"delta": {"content": text[i:i + 8]}}]})
            time.sleep(0.03)
        self._sse({"choices": [{"delta": {}, "finish_reason": "stop"}]})
        self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()

    def _anthropic(self, body):
        stream = body.get("stream", False)
        if not stream:
            self._json({"content": [{"type": "text", "text": "pong"}]})
            return

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "keep-alive")
        self.end_headers()

        self.wfile.write(b"event: message_start\ndata: {\"type\":\"message_start\"}\n\n")
        for i in range(0, len(REASONING), 12):
            self._sse({"type": "content_block_delta", "index": 0,
                       "delta": {"type": "thinking_delta", "thinking": REASONING[i:i + 12]}})
            time.sleep(0.03)
        for i in range(0, len(REPLY), 8):
            self._sse({"type": "content_block_delta", "index": 0,
                       "delta": {"type": "text_delta", "text": (self.note + REPLY)[i:i + 8]}})
            time.sleep(0.03)
        self._sse({"type": "message_stop"})

    def _json(self, data):
        payload = json.dumps(data, ensure_ascii=False).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8765), Handler).serve_forever()
