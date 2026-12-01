from seed_demo import seed
import uvicorn
if __name__=='__main__':
 seed();uvicorn.run('backend.main:app',host='127.0.0.1',port=8000)
