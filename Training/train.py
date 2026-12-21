"""Offline rank-8 LoRA on FunctionGemma. Run from repository root after dataset.sh."""
import json, hashlib, math, sys, time, struct
from pathlib import Path
import torch
from torch.nn import functional as F
from transformers import Gemma3ForCausalLM
from safetensors.torch import save_file, load_file

torch.set_num_threads(6)
torch.manual_seed(79)
root = Path('.build/gemma')
training = Path('Training')
vocab = json.loads((training/'vocab.json').read_text())
base = root/'base/model.safetensors'
with base.open('rb') as f:
    assert hashlib.file_digest(f,'sha256').hexdigest()=='af4f8a7c4c5eb82291759fd828720c7bcfcb92a5274556d13dde3caccf5f427b'
assert json.loads((base.parent/'config.json').read_text())==json.loads((training/'config.json').read_text())
datasets = [[json.loads(l) for l in (root/(s+'.jsonl')).read_text().splitlines()] for s in ('train','valid','test')]
ids=set()
for rows in datasets:
    local={r['anchor'] for r in rows}|{a['source'] for r in rows for a in r['options']}
    assert ids.isdisjoint(local)
    ids.update(local)
    print(len(rows),'decisions',len(local),'unique sources')
contexts=sorted({tuple(a['tokens']) for rows in datasets for r in rows for a in r['options']})
assert set(t for x in contexts for t in x)<=set(vocab.values()) and all(len(x)==8 for x in contexts)
dictionary={x:i for i,x in enumerate(contexts)}
print('contexts',len(contexts))
def arrays(rows):
    n=max(len(r['options']) for r in rows)
    keys=torch.tensor([[dictionary[tuple(o['tokens'])] for o in r['options']]+[-1]*(n-len(r['options'])) for r in rows])
    rewards=torch.tensor([[o['reward'] for o in r['options']]+[-100]*(n-len(r['options'])) for r in rows])
    return keys,rewards,torch.tensor([r['target'] for r in rows])
train,valid,test=map(arrays,datasets)
net=Gemma3ForCausalLM.from_pretrained(base.parent,dtype=torch.float32,local_files_only=True,attn_implementation='eager').eval()
net.requires_grad_(False)
model=net.model
last=model.layers[-1]
head=(net.lm_head.weight[vocab['▁Yes']]-net.lm_head.weight[vocab['▁No']]).contiguous()
print('parameters',sum(x.numel() for x in net.parameters()))
# Symmetric weight-only 8-bit storage. The calibration and the training use this same
# dequantized backbone. No activations from validation/test participate in training.
def quantize(w):
    scale=w.abs().amax(dim=1,keepdim=True).clamp(min=1e-10)/127
    return (w/scale).round().clamp(-127,127).to(torch.int8),scale
def snap(w):
    q,s=quantize(w)
    w.copy_(q.float()*s)
for layer in model.layers:
    for m in layer.modules():
        if isinstance(m,torch.nn.Linear): snap(m.weight)
# Cache final-token residual, frozen MLP input to down_proj and base output.
# All upstream weights are frozen and the output decision reads only that token.
def cache():
    store=[[],[],[]]
    def capture(i):
        def hook(module,args,out):
            store[i].append(args[0][:,-1].clone())
            if i==1: store[2].append(out[:,-1].clone())
        return hook
    a=last.pre_feedforward_layernorm.register_forward_hook(capture(0))
    b=last.mlp.down_proj.register_forward_hook(capture(1))
    refs=[]
    for batch in torch.tensor(contexts).split(64):
        h=model(input_ids=batch,use_cache=False).last_hidden_state[:,-1]
        refs.append(h@head)
    a.remove()
    b.remove()
    return tuple(torch.cat(t) for t in (*store,refs))
key=hashlib.sha256(json.dumps(contexts).encode()+Path(__file__).read_bytes()).hexdigest()[:15]
file=root/('cache-'+key+'.pt')
if not file.exists():
    start=time.monotonic()
    torch.save(cache(),file)
    print('cache time',time.monotonic()-start)
residual,x,base_out,ref=torch.load(file,weights_only=True)
def score(residual,output):
    return model.norm(residual+last.post_feedforward_layernorm(output))@head
assert (score(residual,base_out)-ref).abs().max()<0.001
def logits(values,keys):
    return values[keys].masked_fill(keys<0,-1e8)
def report(scores,data,rows):
    keys,rewards,y=data
    pred=logits(scores,keys).argmax(-1)
    result={}
    for task in ('star','planet'):
        mask=torch.tensor([r['task']==task for r in rows])
        indices=torch.arange(len(rows))
        gap=rewards[indices,y]-rewards[indices,pred]
        result[task]={'n':int(mask.sum()),'exact':round((pred==y)[mask].float().mean().item(),4),
                      'regret':round(gap[mask].mean().item(),4),
                      'destination':round(sum(r['options'][int(j)]['source']==r['options'][r['target']]['source']
                                          for j,r in zip(pred,rows) if r['task']==task)/int(mask.sum()),4)}
    return result
rank=8
alpha=16
scale=alpha/rank
a=torch.nn.Parameter(torch.randn(rank,x.size(1))*0.015)
b=torch.nn.Parameter(torch.zeros(640,rank))
def adapt(idx):
    return score(residual[idx],base_out[idx]+F.linear(F.linear(x[idx],a),b)*scale)
def fit():
    torch.set_num_threads(4)
    optim=torch.optim.AdamW([a,b],lr=0.002,weight_decay=0.01)
    best=float('inf')
    saved=root/'Parallax-r8.safetensors'
    print('valid base',report(ref,valid,datasets[1]))
    for epoch in range(20):
        for sel in torch.randperm(len(train[0])).split(128):
            keys,teach,y=[v[sel] for v in train]
            optim.zero_grad(set_to_none=True)
            unique,reverse=keys.unique(return_inverse=True)
            pred=adapt(unique)[reverse].masked_fill(keys<0,-1e8)
            soft=F.softmax(teach/0.4,-1)
            loss=0.7*F.cross_entropy(pred,soft)+0.3*F.cross_entropy(pred,y)
            loss.backward()
            torch.nn.utils.clip_grad_norm_([a,b],1)
            optim.step()
        with torch.no_grad():
            scores=adapt(slice(None))
            loss=F.cross_entropy(logits(scores,valid[0]),valid[2]).item()
            if loss<best:
                best=loss
                save_file({'model.layers.17.mlp.down_proj.lora_A.weight':a.detach(),
                           'model.layers.17.mlp.down_proj.lora_B.weight':b.detach()},str(saved),
                          metadata={'rank':'8','alpha':'16','base':'unsloth/functiongemma-270m-it','epoch':str(epoch+1)})
            if epoch%2==0: print('epoch',epoch+1,round(loss,4),report(scores,valid,datasets[1]))
    pair=load_file(str(saved))
    a.data.copy_(pair['model.layers.17.mlp.down_proj.lora_A.weight'])
    b.data.copy_(pair['model.layers.17.mlp.down_proj.lora_B.weight'])
if __name__=='__main__':
    fit()
    with torch.no_grad():
        final=adapt(slice(None))
        w=last.mlp.down_proj.weight
        w.add_(scale*(b@a))
        snap(w)
        deployed=score(residual,F.linear(x,w))
        results={'base':report(ref,test,datasets[2]),'adapter':report(final,test,datasets[2]),
                 'mergedQ8':report(deployed,test,datasets[2])}
        for task in ('star','planet'):
            rows=[r for r in datasets[2] if r['task']==task]
            results.setdefault('rules',{})[task]=dict(exact=sum(r['baseline']==r['target'] for r in rows)/len(rows),
                destination=sum(r['options'][r['baseline']]['source']==r['options'][r['target']]['source'] for r in rows)/len(rows))
        # The old guide selected only the planet, never a lens.
        results['rules']['planet'].pop('exact')
        print('TEST',results)
        (root/'metrics.json').write_text(json.dumps(results,indent=2))
        torch.save(deployed,root/'scores.pt')
        from export import write
        write(model,head,sorted(vocab.values()),root,contexts,deployed,datasets[2])
