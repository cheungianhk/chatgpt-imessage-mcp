"""Subprocess tests; never read real Messages or send texts.

IMESSAGE_TEST_BINARY=/absolute/path/imessage-mcp python3 Tests/DotIntegrationTests.py
"""
import json
import os
import pathlib
import subprocess
import tempfile
import unittest

BINARY = pathlib.Path(os.environ.get('IMESSAGE_TEST_BINARY', 'build/local/iMessage MCP.app/Contents/MacOS/imessage-mcp')).resolve()


class DotIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='dot-integration-')
        self.addCleanup(self.temp.cleanup)
        self.root = pathlib.Path(self.temp.name)
        self.config = self.root / 'config.json'
        self.config.write_text(json.dumps({'send': 'off', 'allowed_chats': []}))
        self.env = dict(os.environ, IMESSAGE_DB=str(self.root / 'absent.db'))

    def rpc(self, data):
        p = subprocess.run([str(BINARY), 'serve', '--dot', '--config', str(self.config)],
                           input=data, capture_output=True, env=self.env, timeout=15)
        self.assertEqual(p.returncode, 0, p.stderr.decode())
        return [json.loads(line) for line in p.stdout.splitlines()]

    def test_framing_errors_and_recovery(self):
        frames = [
            {'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {'protocolVersion': '2025-06-18'}},
            {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
            {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
            {'jsonrpc': '2.0', 'id': 3, 'method': 'tools/call', 'params': {'name': 'get_status'}},
        ]
        data = b'\n'.join(json.dumps(f).encode() for f in frames) + b'\n'
        data += b'{broken\n' + b'x' * 300_000 + b'\n'
        data += b'{"jsonrpc":"2.0","id":4,"method":"ping"}\n'
        replies = self.rpc(data)
        self.assertEqual(len(replies), 6)
        self.assertEqual(replies[0]['result']['protocolVersion'], '2025-06-18')
        send = next(t for t in replies[1]['result']['tools'] if t['name'] == 'send_message')
        self.assertIn('request_id', send['inputSchema']['required'])
        self.assertIn('Sending: off', replies[2]['result']['content'][0]['text'])
        self.assertEqual(replies[3]['error']['code'], -32700)
        self.assertEqual(replies[4]['error']['code'], -32600)
        self.assertEqual(replies[5]['id'], 4)

    def test_unterminated_request_is_not_executed(self):
        self.assertEqual(self.rpc(b'{"jsonrpc":"2.0","id":1,"method":"ping"}'), [])

    def test_long_lived_pipe_replies_before_stdin_closes(self):
        import selectors
        p = subprocess.Popen([str(BINARY), 'serve', '--dot', '--config', str(self.config)],
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=self.env)
        try:
            p.stdin.write(b'{"jsonrpc":"2.0","id":7,"method":"ping"}\n')
            p.stdin.flush()
            with selectors.DefaultSelector() as selector:
                selector.register(p.stdout, selectors.EVENT_READ)
                self.assertTrue(selector.select(5), 'server buffered a complete request instead of replying')
            self.assertEqual(json.loads(p.stdout.readline())['id'], 7)
        finally:
            p.stdin.close()
            p.wait(timeout=5)
            p.stdout.close()
            p.stderr.close()

    def test_setup_isolated_config_and_shell_quoting(self):
        folder = self.root / "Dot's folder $HOME `echo literal`"
        p = subprocess.run([str(BINARY), 'setup', '--client', 'dot', '--directory', str(folder)],
                           capture_output=True, timeout=15)
        self.assertEqual(p.returncode, 0, p.stderr.decode())
        config = json.loads((folder / 'config.json').read_text())
        self.assertFalse(config['allow_all_chats'])
        self.assertEqual(config['send'], 'off')
        for name in ['server.sh', 'tunnel.sh']:
            path = folder / name
            self.assertEqual(path.stat().st_mode & 0o777, 0o700)
            subprocess.run(['/bin/bash', '-n', str(path)], check=True)
        p = subprocess.run([str(folder / 'server.sh')],
                           input=b'{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_status"}}\n',
                           capture_output=True, timeout=15)
        self.assertEqual(p.returncode, 0, p.stderr.decode())
        self.assertIn('0 explicitly allowed', json.loads(p.stdout)['result']['content'][0]['text'])
        # A mock only records argv, demonstrating the launcher path remains one literal argument.
        mock = self.root / 'tunnel-client'
        captured = self.root / 'argv.json'
        mock.write_text('#!/usr/bin/env python3\nimport json,sys,pathlib\npathlib.Path(' + repr(str(captured)) + ').write_text(json.dumps(sys.argv[1:]))\n')
        mock.chmod(0o700)
        p = subprocess.run([str(folder / 'tunnel.sh'), 'init', 'tunnel_fixture'],
                           env=dict(os.environ, TUNNEL_CLIENT=str(mock)), capture_output=True, timeout=15)
        self.assertEqual(p.returncode, 0, p.stderr.decode())
        args = json.loads(captured.read_text())
        import shlex
        self.assertEqual(shlex.split(args[args.index('--mcp-command') + 1]), [str(folder / 'server.sh')])
        self.assertEqual(args[args.index('--profile-dir') + 1], str(folder / 'tunnel-profile'))

    def test_unknown_setup_client_fails(self):
        p = subprocess.run([str(BINARY), 'setup', '--client', 'typo'], capture_output=True, timeout=15)
        self.assertNotEqual(p.returncode, 0)


if __name__ == '__main__':
    unittest.main()
