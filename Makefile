.PHONY: release test
release:
	python3 scripts/build.py release

test:
	python3 scripts/build.py test
