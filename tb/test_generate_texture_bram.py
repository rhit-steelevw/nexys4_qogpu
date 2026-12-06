"""Texture importer regressions using synthetic files; no user images required."""
import csv
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import generate_cube_bram as cube
import generate_texture_bram as textures
from PIL import Image


class TextureBramTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.directory = Path(self.temporary.name)
        self.base = self.directory / "base.txt"
        self.original = cube.build_image()
        textures.write_bram(self.base, self.original)
        self.script = Path(textures.__file__).resolve()

    def image(self, name, color, size=(32, 32), mode="RGB"):
        path = self.directory / name
        Image.new(mode, size, color).save(path)
        return path

    def cli(self, *arguments):
        return subprocess.run([sys.executable, str(self.script), *map(str, arguments)],
                              capture_output=True, text=True)

    def test_asymmetric_grid_sampling_and_row_order(self):
        path = self.directory / "grid.png"
        image = Image.new("RGB", (320, 160))
        for y in range(160):
            for x in range(320):
                u, v = x // 20, y // 10
                image.putpixel((x, y), (u * 17, v * 17, ((u + v) % 16) * 17))
        image.save(path)
        samples = textures.sample_texture(path)
        self.assertEqual(len(samples), 256)
        for p, sample in enumerate(samples):
            u, v = p % 16, p // 16
            self.assertEqual(sample[:7],
                             (u, v, u * 20, v * 10, u * 17, v * 17, ((u+v)%16)*17))

    def test_non_multiple_dimensions_use_floor_steps(self):
        path = self.directory / "uneven.png"
        image = Image.new("RGB", (37, 53))
        for y in range(53):
            for x in range(37):
                image.putpixel((x,y), (x,y,0))
        image.save(path)
        for u,v,sx,sy,r,g,b,packed in textures.sample_texture(path):
            self.assertEqual((sx,sy,r,g), (u*37//16,v*53//16,u*37//16,v*53//16))

    def test_channel_quantization_and_word_lane_order(self):
        path = self.image("lanes.png", (0,0,0), size=(16,16))
        with Image.open(path) as image:
            for u, color in enumerate(((255,0,0),(0,255,0),(0,0,255),(255,255,255))):
                image.putpixel((u,0),color)
            image.save(path)
        words, base = textures.load_bram(self.base)
        result, rows = textures.apply_textures(words, base, [(1,path)])
        self.assertEqual(result[base], 0xFF031CE0)
        self.assertEqual([r[-1] for r in rows[:4]], [0,1,2,3])
        self.assertEqual(textures.rgb332(31,31,63), 0)
        self.assertEqual(textures.rgb332(32,32,64), 0x25)

    def test_cli_csv_and_in_place_preserve_other_regions(self):
        path = self.image("red.png", (255,0,0))
        listing = self.directory / "texels.csv"
        completed = self.cli("--input", self.base, "--csv", listing, f"3={path}")
        self.assertEqual(completed.returncode, 0, completed.stderr)
        result, base = textures.load_bram(self.base)
        for i, word in enumerate(result):
            self.assertEqual(word, 0xE0E0E0E0 if base+128 <= i < base+192
                             else self.original[i])
        with listing.open(newline="") as f:
            rows = list(csv.DictReader(f))
        self.assertEqual(len(rows),256)
        self.assertEqual((rows[0]["texture_id"],rows[0]["word_address"]),("3",str(base+128)))
        self.assertEqual((rows[-1]["u"],rows[-1]["v"]),("15","15"))
        # A second run updates ID 1 but preserves previously imported ID 3.
        blue = self.image("blue.png",(0,0,255))
        completed = self.cli("--input",self.base,f"1={blue}")
        self.assertEqual(completed.returncode,0,completed.stderr)
        result,_ = textures.load_bram(self.base)
        self.assertEqual(result[base],0x03030303)
        self.assertEqual(result[base+128],0xE0E0E0E0)

    def test_six_ids_and_non_cube_face_counts(self):
        for count in (2,13,165):
            words = cube.build_image(cube.VERTICES,(cube.FACES*14)[:count])
            textures.write_bram(self.base,words)
            words,base = textures.load_bram(self.base)
            sources = [(i,self.image(f"t{i}.png",(255,255,255))) for i in range(1,7)]
            result,rows = textures.apply_textures(words,base,sources)
            self.assertEqual(result[:base],words[:base])
            self.assertEqual(result[base:base+384],[0xFFFFFFFF]*384)
            self.assertEqual(result[base+384:],words[base+384:])
            self.assertEqual(len(rows),6*256)
            self.assertEqual(result[1023],count)

    def test_alpha_is_discarded_without_blending(self):
        path = self.image("alpha.png",(255,0,0,0),mode="RGBA")
        self.assertEqual(textures.sample_texture(path)[0][-1],0xE0)

    def test_errors_do_not_modify_bram(self):
        good = self.image("good.png",(1,2,3))
        small = self.image("small.png",(0,0,0),size=(15,32))
        cases = [
            (f"1={good}",f"1={good}"),
            (f"0={good}",),
            (f"7={good}",),
            (f"1={small}",),
            (f"1={good}",f"2={self.directory / 'missing.png'}"),
        ]
        before = self.base.read_bytes()
        for args in cases:
            with self.subTest(args=args):
                result=self.cli("--input",self.base,*args)
                self.assertNotEqual(result.returncode,0)
                self.assertEqual(self.base.read_bytes(),before)

    def test_minecraft_grass_scene_ids_uvs_and_packed_image(self):
        root = Path(__file__).resolve().parents[1]
        words, base = textures.load_bram(root / "rtl/data/cube_init.txt")
        self.assertEqual(words[1023], 12)
        expected_ids = (3,3,2,3,1,3)
        for i, vertex in enumerate(cube.VERTICES):
            x,y,z,u,v,texture_id = vertex
            self.assertEqual(texture_id, expected_ids[i // 4])
            self.assertEqual(words[6*i+3:6*i+6], [u,v,texture_id])
            if texture_id == 3:
                self.assertEqual(v, 0 if y == 1 else 15)
        for face in cube.FACES:
            self.assertEqual(len({cube.VERTICES[i-1][5] for i in face}), 1)
        image_dir = root / "rtl/data/textures/minecraft_grass"
        for texture_id, name in ((1,"grass_carried.png"),(2,"dirt.png"),
                                 (3,"grass_side_carried.png")):
            with Image.open(image_dir / name) as image:
                self.assertEqual(image.size, (16,16))
                image = image.convert("RGB")
                for v in range(16):
                    for u in range(16):
                        r,g,b = image.getpixel((u,v))
                        expected = ((r >> 5) << 5) | ((g >> 5) << 2) | (b >> 6)
                        p = 16*v+u
                        packed = words[base+64*(texture_id-1)+p//4]
                        self.assertEqual((packed >> (8*(p%4))) & 255, expected)
        self.assertEqual(words[base+192:1023], [0]*(1023-base-192))

    def test_malformed_bram_and_header_rejected(self):
        self.base.write_text("0"*32+"\n",encoding="ascii")
        with self.assertRaises(ValueError): textures.load_bram(self.base)
        words=self.original.copy();words[1023]=0
        textures.write_bram(self.base,words)
        with self.assertRaises(ValueError): textures.load_bram(self.base)


if __name__ == "__main__":
    unittest.main()
