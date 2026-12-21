"""Small fixed-vocabulary deployment format for the native iOS forward pass."""
import torch, json, struct, hashlib

def write(model,head,ids,root,contexts,scores,examples):
    path=root/'Parallax.g8'
    with path.open('wb') as f:
        def array(x):
            f.write(x.contiguous().numpy().tobytes())
        def norm(layer):
            array(1+layer.weight)
        def matrix(layer):
            w=layer.weight
            s=w.abs().amax(dim=1,keepdim=True).clamp(min=1e-10)/127
            array(s)
            array((w/s).round().clamp(-127,127).to(torch.int8))
        f.write(b'PG08')
        f.write(struct.pack('<I',len(ids)))
        array(torch.tensor(ids,dtype=torch.int32))
        array(model.embed_tokens(torch.tensor(ids)))
        array(head)
        norm(model.norm)
        for kind in ['sliding_attention','full_attention']:
            cs,sn=model.rotary_emb(head,torch.arange(8).unsqueeze(0),kind)
            array(cs[0,:,:128])
            array(sn[0,:,:128])
        for layer in model.layers:
            a=layer.self_attn
            for m in (layer.input_layernorm,a.q_norm,a.k_norm,layer.post_attention_layernorm,
                      layer.pre_feedforward_layernorm,layer.post_feedforward_layernorm): norm(m)
            for m in (a.q_proj,a.k_proj,a.v_proj,a.o_proj,layer.mlp.gate_proj,layer.mlp.up_proj,layer.mlp.down_proj):
                matrix(m)
    print(path,path.stat().st_size,hashlib.sha256(path.read_bytes()).hexdigest())
    # Fixtures contain only output scores and input token IDs. Never bundled in the app.
    refs=dict(zip(contexts,scores.tolist()))
    test=sorted({tuple(a['tokens']) for r in examples for a in r['options']})
    (root/'reference.json').write_text(json.dumps([{'tokens':x,'score':refs[x]} for x in test]))
