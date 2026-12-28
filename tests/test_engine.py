from clipsmith.engine import SYSTEM_PROMPT, Engine, EngineError
from tests.support import FakeServerCase


class EngineTest(FakeServerCase):
    def test_request_matches_upstream(self):
        with Engine(self.model) as engine:
            tokens, _ = engine.generate("synth pad", seed=7, max_tokens=300)
        self.assertEqual(tokens[0], 128256)
        start, tokenize, complete = self.records()
        self.assertEqual(start["argv"][start["argv"].index("--host") + 1], "127.0.0.1")
        self.assertEqual(tokenize["body"]["content"], SYSTEM_PROMPT + "synth pad ")
        self.assertTrue(tokenize["body"]["add_special"])
        body = complete["body"]
        self.assertEqual(body["prompt"], [128000, 1, 2, 183282])
        expected = {"seed": 7, "n_predict": 300, "temperature": 1.0, "top_p": 0.98, "top_k": 0, "min_p": 0.0,
                    "cache_prompt": False, "return_tokens": True}
        self.assertEqual({k: body[k] for k in expected}, expected)
        self.assert_server_stopped()

    def test_stopped_after_failure(self):
        with self.assertRaises(RuntimeError), Engine(self.model):
            raise RuntimeError
        self.assert_server_stopped()

    def test_request_error(self):
        self.set_env(FAKE_MODE="error")
        with self.assertRaisesRegex(EngineError, "500"), Engine(self.model) as engine:
            engine.generate("x", seed=1)
        self.assert_server_stopped()

    def test_server_dies(self):
        self.set_env(FAKE_MODE="die")
        with self.assertRaisesRegex(EngineError, "cannot load model"), Engine(self.model):
            pass

    def test_missing_model_and_binary(self):
        with self.assertRaisesRegex(EngineError, "clipsmith fetch"), Engine(self.tmp / "none.gguf"):
            pass
        self.set_env(PATH="/nonexistent")
        with self.assertRaisesRegex(EngineError, "llama.cpp"), Engine(self.model):
            pass
