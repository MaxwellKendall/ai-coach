"""TKL-751: scenario prompts exported from the result bundle get the scenario's name."""
import importlib.util
import json
import os
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("scenario_attachments", os.path.join(HERE, "..", "scenario-attachments.py"))
scenario_attachments = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scenario_attachments)


class RenameTests(unittest.TestCase):
    def test_names_each_prompt_after_its_scenario(self):
        with tempfile.TemporaryDirectory() as raw, tempfile.TemporaryDirectory() as out:
            with open(os.path.join(raw, "AB.txt"), "w") as f:
                f.write("Goals: Bench 225.")
            manifest = [{"testIdentifier": "LifterScenarioTests/x()", "attachments": [{
                "exportedFileName": "AB.txt",
                "suggestedHumanReadableName": "1.4 typical - designer prompt_0_8C042159-D87E-494D-A451-99E8D9D1B7B8.txt"}]},
                {"testIdentifier": "LifterScenarioTests/y()", "attachments": []}]
            with open(os.path.join(raw, "manifest.json"), "w") as f:
                json.dump(manifest, f)
            self.assertEqual(scenario_attachments.rename(raw, out), ["1.4 typical - designer prompt.txt"])
            with open(os.path.join(out, "1.4 typical - designer prompt.txt")) as f:
                self.assertEqual(f.read(), "Goals: Bench 225.")


if __name__ == "__main__":
    unittest.main()
