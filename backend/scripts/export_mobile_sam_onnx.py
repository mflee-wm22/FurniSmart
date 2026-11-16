"""Export MobileSAM with a smaller input (e.g. 512 instead of 1024) to ONNX: encoder + single-mask decoder.

Usage: python export_sam_small.py <checkpoint mobile_sam.pt> <size> <out_dir>
Encoder input: float32 [1, 3, S, S], already normalised (pixel mean/std) and zero-padded.
Decoder: the same interface as the official SAM ONNX decoder; point coords in S-pixel units.
"""
import sys
import warnings
from pathlib import Path

import torch
from mobile_sam.modeling import MaskDecoder, PromptEncoder, Sam, TinyViT, TwoWayTransformer
from mobile_sam.utils.onnx import SamOnnxModel

warnings.filterwarnings("ignore")
ckpt, S, out = sys.argv[1], int(sys.argv[2]), Path(sys.argv[3])
out.mkdir(parents=True, exist_ok=True)
emb = S // 16


def forward_features(self, x):
    """TinyViT.forward_features with the hard-coded 64 x 64 grid replaced by S/16."""
    x = self.patch_embed(x)
    for layer in self.layers:
        x = layer(x)
    b, _, c = x.size()
    x = x.view(b, emb, emb, c).permute(0, 3, 1, 2)
    return self.neck(x)


TinyViT.forward_features = forward_features
sam = Sam(
    image_encoder=TinyViT(img_size=S, in_chans=3, num_classes=1000, embed_dims=[64, 128, 160, 320],
                          depths=[2, 2, 6, 2], num_heads=[2, 4, 5, 10], window_sizes=[7, 7, 14, 7],
                          mlp_ratio=4., drop_rate=0., drop_path_rate=0.0, use_checkpoint=False,
                          mbconv_expand_ratio=4.0, local_conv_size=3, layer_lr_decay=0.8),
    prompt_encoder=PromptEncoder(embed_dim=256, image_embedding_size=(emb, emb), input_image_size=(S, S),
                                 mask_in_chans=16),
    mask_decoder=MaskDecoder(num_multimask_outputs=3,
                             transformer=TwoWayTransformer(depth=2, embedding_dim=256, mlp_dim=2048, num_heads=8),
                             transformer_dim=256, iou_head_depth=3, iou_head_hidden_dim=256),
    pixel_mean=[123.675, 116.28, 103.53], pixel_std=[58.395, 57.12, 57.375],
)
state = torch.load(ckpt, map_location="cpu")
missing, unexpected = sam.load_state_dict(state, strict=False)
print("missing", missing, "unexpected", unexpected)
sam.eval()


class Encoder(torch.nn.Module):
    def __init__(self, m):
        super().__init__()
        self.m = m

    def forward(self, x):
        return self.m(x)


with torch.no_grad():
    x = torch.randn(1, 3, S, S)
    torch.onnx.export(Encoder(sam.image_encoder), (x,), str(out / f"mobile_sam_encoder_{S}.onnx"),
                      input_names=["image"], output_names=["image_embeddings"], opset_version=17,
                      dynamo=False)
    dec = SamOnnxModel(sam, return_single_mask=True)
    dummy = {
        "image_embeddings": torch.randn(1, 256, emb, emb),
        "point_coords": torch.randint(0, S, (1, 5, 2), dtype=torch.float),
        "point_labels": torch.randint(0, 4, (1, 5), dtype=torch.float),
        "mask_input": torch.randn(1, 1, 4 * emb, 4 * emb),
        "has_mask_input": torch.tensor([1], dtype=torch.float),
        "orig_im_size": torch.tensor([S, S], dtype=torch.float),
    }
    torch.onnx.export(dec, tuple(dummy.values()), str(out / f"mobile_sam_decoder_{S}.onnx"),
                      input_names=list(dummy.keys()), output_names=["masks", "iou_predictions", "low_res_masks"],
                      dynamic_axes={"point_coords": {1: "num_points"}, "point_labels": {1: "num_points"}},
                      opset_version=17, dynamo=False)
for f in out.glob(f"*_{S}.onnx"):
    print(f.name, f.stat().st_size)
