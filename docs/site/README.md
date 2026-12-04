# Help website

`doc/vimoi.txt` and `doc/vimoi.cnx` are the sources. The Python standard-library
builder preserves help layout, turns help tags into stable HTML anchors, and
links references outside example blocks. README links use these tags rather
than source line numbers; tags should remain stable when moving text.

```sh
python3 -m unittest discover -s docs/site -p 'test_*.py'
python3 docs/site/build.py
python3 -m http.server --directory _site 8000
```

Open `http://localhost:8000`. Output in `_site/` is ignored by Git. The Pages
workflow builds and validates pull requests; pushes to main deploy the same
output with `upload-pages-artifact` and `deploy-pages`, without committing HTML.
The repository's Pages publishing source must be **GitHub Actions**.
